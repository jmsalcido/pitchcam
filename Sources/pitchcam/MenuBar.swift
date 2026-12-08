import AppKit
import AVFoundation
import Carbon.HIToolbox
import ScreenCaptureKit
import ServiceManagement

/// Menu bar front end: pick what to record, camera and mic from the status
/// item; global shortcuts start and stop without opening the menu.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private enum Phase: Equatable { case idle, starting, recording, saving(Double) }
    private enum Choice { case area, display(CGDirectDisplayID), window(CGWindowID), screenUnderMouse }

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var phase: Phase = .idle
    private var session: RecordingSession?
    private var ticker: Timer?
    private var hotkeys: [HotKey] = []
    private var lastSaved: URL?

    private let shortcutMods: NSEvent.ModifierFlags = [.control, .option, .command]

    func start() {
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        item.button?.imagePosition = .imageLeading
        updateButton()

        hotkeys = [
            HotKey(key: kVK_ANSI_R, id: 1) { [weak self] in self?.shortcut(.area) },
            HotKey(key: kVK_ANSI_S, id: 2) { [weak self] in self?.shortcut(.screenUnderMouse) },
            HotKey(key: kVK_ANSI_P, id: 3) { [weak self] in self?.togglePause() },
        ]

        // Ask once up front so the first pitch isn't blocked by a prompt.
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }

        // Say right away when recordings can't be saved, not only on the first Record.
        if Compressor.tool("ffmpeg") == nil {
            Task { @MainActor [weak self] in self?.ffmpegMissingAlert() }
        }
    }

    // MARK: - Status item

    private func updateButton() {
        guard let b = item.button else { return }
        func symbol(_ name: String, _ color: NSColor? = nil) -> NSImage? {
            var cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            if let color { cfg = cfg.applying(.init(paletteColors: [color])) }
            let img = NSImage(systemSymbolName: name, accessibilityDescription: "PitchCam")?.withSymbolConfiguration(cfg)
            img?.isTemplate = color == nil
            return img
        }
        switch phase {
        case .idle:
            b.image = symbol("record.circle")
            b.title = ""
        case .starting:
            b.image = symbol("record.circle", .systemOrange)
            b.title = ""
        case .recording:
            let paused = session?.paused ?? false
            b.image = paused ? symbol("pause.circle.fill", .systemYellow) : symbol("record.circle.fill", .systemRed)
            b.title = " " + formatTime(session?.elapsed ?? 0)
        case .saving(let p):
            b.image = symbol("arrow.down.circle")
            b.title = " \(Int(p * 100))%"
        }
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        switch phase {
        case .idle: buildIdleMenu(menu)
        case .starting:
            menu.addItem(disabled("Starting…"))
            menu.addItem(.separator())
            menu.addItem(ActionItem("Cancel") { [weak self] in self?.discard() })
        case .recording: buildRecordingMenu(menu)
        case .saving(let p):
            menu.addItem(disabled("Saving… \(Int(p * 100))%"))
        }
    }

    private func buildIdleMenu(_ m: NSMenu) {
        m.addItem(ActionItem("Record Area…", key: "r", mods: shortcutMods, symbol: "rectangle.dashed") { [weak self] in
            self?.record(.area)
        })

        let screens = NSScreen.screens
        if screens.count == 1 {
            m.addItem(ActionItem("Record Entire Screen", key: "s", mods: shortcutMods, symbol: "display") { [weak self] in
                self?.record(.display(Geo.displayID(of: screens[0])))
            })
        } else {
            let sub = NSMenu()
            sub.addItem(ActionItem("Screen Under Pointer", key: "s", mods: shortcutMods) { [weak self] in
                self?.record(.screenUnderMouse)
            })
            sub.addItem(.separator())
            for (i, s) in screens.enumerated() {
                let id = Geo.displayID(of: s)
                sub.addItem(ActionItem("\(i + 1). \(s.localizedName)") { [weak self] in self?.record(.display(id)) })
            }
            m.addItem(submenu("Record Entire Screen", symbol: "display", sub))
        }

        let wins = Targets.quickWindows()
        let winMenu = NSMenu()
        if wins.isEmpty {
            winMenu.addItem(disabled(CGPreflightScreenCaptureAccess() ? "No windows" : "Needs Screen Recording permission"))
        }
        for w in wins {
            let title = w.title.isEmpty ? w.app : "\(w.app) — \(w.title.prefix(50))"
            let it = ActionItem(title) { [weak self] in self?.record(.window(w.id)) }
            if let icon = NSRunningApplication(processIdentifier: w.pid)?.icon {
                icon.size = NSSize(width: 16, height: 16)
                it.image = icon
            }
            winMenu.addItem(it)
        }
        m.addItem(submenu("Record Window", symbol: "macwindow", winMenu))

        m.addItem(.separator())
        m.addItem(cameraMenu())
        m.addItem(micMenu())
        m.addItem(bubbleMenu())
        m.addItem(ActionItem("Record Computer Sound", state: Prefs.systemAudio) { Prefs.systemAudio.toggle() })
        m.addItem(ActionItem("3-Second Countdown", state: Prefs.countdown) { Prefs.countdown.toggle() })

        m.addItem(.separator())
        if let last = lastSaved, FileManager.default.fileExists(atPath: last.path) {
            m.addItem(ActionItem("Show Last Recording", symbol: "film") {
                NSWorkspace.shared.activateFileViewerSelecting([last])
            })
        }
        m.addItem(ActionItem("Open Recordings Folder", symbol: "folder") {
            let dir = RecordSettings().outDir
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.open(dir)
        })
        m.addItem(ActionItem("Open at Login", state: SMAppService.mainApp.status == .enabled) { [weak self] in
            self?.toggleLoginItem()
        })
        m.addItem(.separator())
        m.addItem(disabled("⌃⌥⌘R area · ⌃⌥⌘S screen · ⌃⌥⌘P pause"))
        m.addItem(ActionItem("About PitchCam") { Credits.showAboutPanel() })
        m.addItem(ActionItem("Quit PitchCam", key: "q", mods: .command) { NSApp.terminate(nil) })
    }

    private func buildRecordingMenu(_ m: NSMenu) {
        let paused = session?.paused ?? false
        m.addItem(disabled("\(paused ? "Paused" : "Recording")  \(formatTime(session?.elapsed ?? 0))"))
        if let label = session?.target.label { m.addItem(disabled(label)) }
        m.addItem(.separator())
        m.addItem(ActionItem("Stop & Save", key: "r", mods: shortcutMods, symbol: "stop.fill") { [weak self] in self?.stopAndSave() })
        m.addItem(ActionItem(paused ? "Resume" : "Pause", key: "p", mods: shortcutMods,
                             symbol: paused ? "play.fill" : "pause.fill") { [weak self] in self?.togglePause() })
        m.addItem(ActionItem("Restart", symbol: "arrow.counterclockwise") { [weak self] in self?.restart() })
        m.addItem(.separator())
        m.addItem(ActionItem("Discard Recording", symbol: "trash") { [weak self] in self?.confirmDiscard() })
    }

    private func cameraMenu() -> NSMenuItem {
        let cams = Devices.cameras()
        let current = Prefs.camera()
        let sub = NSMenu()
        for c in cams {
            var title = c.localizedName
            if c.isSuspended { title += " (off)" } else if Devices.isVirtual(c) { title += " (virtual)" }
            sub.addItem(ActionItem(title, state: current?.uniqueID == c.uniqueID) { Prefs.cameraID = c.uniqueID })
        }
        if !cams.isEmpty { sub.addItem(.separator()) }
        sub.addItem(ActionItem("No Camera", state: current == nil) { Prefs.cameraID = Prefs.none })
        return submenu("Camera: \(current?.localizedName ?? "None")", symbol: "video", sub)
    }

    private func micMenu() -> NSMenuItem {
        let mics = Devices.microphones()
        let current = Prefs.microphone()
        let def = AVCaptureDevice.default(for: .audio)?.uniqueID
        let sub = NSMenu()
        for mic in mics {
            let title = mic.localizedName + (mic.uniqueID == def ? " (system default)" : "")
            sub.addItem(ActionItem(title, state: current?.uniqueID == mic.uniqueID) { Prefs.micID = mic.uniqueID })
        }
        if !mics.isEmpty { sub.addItem(.separator()) }
        sub.addItem(ActionItem("No Microphone", state: current == nil) { Prefs.micID = Prefs.none })
        return submenu("Microphone: \(current?.localizedName ?? "None")", symbol: "mic", sub)
    }

    private func bubbleMenu() -> NSMenuItem {
        let sub = NSMenu()
        sub.addItem(disabled("Size"))
        for (name, v) in [("Small", 160.0), ("Medium", 220.0), ("Large", 300.0), ("Extra Large", 400.0)] {
            sub.addItem(ActionItem(name, state: abs(Prefs.bubble - v) < 1) { Prefs.bubble = v })
        }
        sub.addItem(.separator())
        sub.addItem(disabled("Corner"))
        for (name, c) in [("Bottom Left", Corner.bl), ("Bottom Right", .br), ("Top Left", .tl), ("Top Right", .tr)] {
            sub.addItem(ActionItem(name, state: Prefs.corner == c) { Prefs.corner = c })
        }
        return submenu("Face Bubble", symbol: "person.crop.circle", sub)
    }

    private func submenu(_ title: String, symbol: String? = nil, _ sub: NSMenu) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        if let symbol { it.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        it.submenu = sub
        return it
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        it.isEnabled = false
        return it
    }

    // MARK: - Recording flow

    private func shortcut(_ choice: Choice) {
        switch phase {
        case .idle: record(choice)
        case .recording: stopAndSave()
        case .starting: discard()
        case .saving: break
        }
    }

    private func record(_ choice: Choice) {
        guard phase == .idle else { return }
        Task { await begin(choice) }
    }

    private func begin(_ choice: Choice) async {
        guard Compressor.tool("ffmpeg") != nil else { ffmpegMissingAlert(); return }
        guard CGPreflightScreenCaptureAccess() else { screenPermissionAlert(); return }

        phase = .starting
        updateButton()
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let target: CaptureTarget
            switch choice {
            case .area:
                guard let t = try await Targets.area(content.displays) else { return reset() }
                target = t
            case .display(let id):
                guard let d = content.displays.first(where: { $0.displayID == id }) else { throw Failure("That screen is gone.") }
                target = try Targets.display(d)
            case .screenUnderMouse:
                let mouse = NSEvent.mouseLocation
                let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
                let id = screen.map(Geo.displayID) ?? CGMainDisplayID()
                guard let d = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first
                else { throw Failure("No screens found.") }
                target = try Targets.display(d)
            case .window(let id):
                guard let w = content.windows.first(where: { $0.windowID == id }) else { throw Failure("That window is no longer open.") }
                target = try Targets.window(w, displays: content.displays)
            }

            let mic = Prefs.microphone()
            if mic != nil, !(await Permissions.ensure(.audio)) {
                throw Failure("Microphone access is off.\n\nSystem Settings → Privacy & Security → Microphone → turn on PitchCam, or pick “No Microphone”.")
            }
            let cam = Prefs.camera()
            if cam != nil, !(await Permissions.ensure(.video)) {
                throw Failure("Camera access is off.\n\nSystem Settings → Privacy & Security → Camera → turn on PitchCam, or pick “No Camera”.")
            }

            let s = RecordingSession(target: target, mic: mic, camera: cam, settings: Prefs.settings)
            s.onPauseRequest = { [weak self] in self?.togglePause() }
            s.onStopRequest = { [weak self] in
                guard let self else { return }
                self.phase == .starting ? self.discard() : self.stopAndSave()
            }
            s.onError = { [weak self] err in
                self?.stopAndSave(error: err)
            }
            session = s
            try await s.start()
            phase = .recording
            updateButton()
            ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateButton() }
            }
        } catch is CancellationError {
            reset()
        } catch {
            reset()
            alert("Couldn’t start recording", error.localizedDescription)
        }
    }

    private func togglePause() {
        guard phase == .recording, let s = session else { return }
        Task {
            do { try await s.togglePause() } catch { alert("Couldn’t resume", error.localizedDescription) }
            updateButton()
        }
    }

    private func restart() {
        guard phase == .recording, let s = session else { return }
        Task {
            do { try await s.restart() } catch { alert("Couldn’t restart", error.localizedDescription) }
            updateButton()
        }
    }

    private func stopAndSave(error: Error? = nil) {
        guard phase == .recording, let s = session else { return }
        ticker?.invalidate()
        phase = .saving(0)
        updateButton()
        Task {
            let segs = await s.finishRecording()
            guard !segs.isEmpty else {
                await s.discard()
                reset()
                alert("Nothing was recorded", error?.localizedDescription ?? "The recording was empty.")
                return
            }
            do {
                let result = try await s.save(segments: segs) { p in
                    Task { @MainActor in
                        guard case .saving = self.phase else { return }
                        self.phase = .saving(p)
                        self.updateButton()
                    }
                }
                lastSaved = result.url
                reset()
                NSWorkspace.shared.activateFileViewerSelecting([result.url])
                if let error { alert("Recording stopped early", "\(error.localizedDescription)\n\nWhat was recorded was saved.") }
            } catch {
                reset()
                alert("Couldn’t save the recording", error.localizedDescription)
            }
        }
    }

    private func confirmDiscard() {
        let a = NSAlert()
        a.messageText = "Discard this recording?"
        a.informativeText = "It will be deleted, not saved."
        a.addButton(withTitle: "Discard")
        a.addButton(withTitle: "Keep Recording")
        a.buttons[0].hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn { discard() }
    }

    private func discard() {
        guard let s = session else { return }
        let wasRecording = phase == .recording
        Task {
            await s.discard()
            if wasRecording { reset() }  // during the countdown, begin() resets when start() throws
        }
    }

    private func reset() {
        ticker?.invalidate()
        ticker = nil
        session = nil
        phase = .idle
        updateButton()
    }

    // MARK: - System

    private func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            alert("Couldn’t change Open at Login", error.localizedDescription)
        }
    }

    private func screenPermissionAlert() {
        CGRequestScreenCaptureAccess()
        let a = NSAlert()
        a.messageText = "PitchCam needs Screen Recording permission"
        a.informativeText = "System Settings → Privacy & Security → Screen & System Audio Recording → turn on PitchCam.\n\nmacOS applies it after PitchCam restarts."
        a.addButton(withTitle: "Open System Settings")
        a.addButton(withTitle: "Restart PitchCam")
        a.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        switch a.runModal() {
        case .alertFirstButtonReturn:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        case .alertSecondButtonReturn:
            relaunch()
        default: break
        }
    }

    private func ffmpegMissingAlert() {
        let a = NSAlert()
        a.messageText = "ffmpeg is needed to save recordings"
        a.informativeText = Compressor.installHelp + "\n\nThen record again. PitchCam finds it on its own."
        a.addButton(withTitle: "Copy Install Command")
        a.addButton(withTitle: "Get Homebrew")
        a.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        switch a.runModal() {
        case .alertFirstButtonReturn:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(Compressor.installCommand, forType: .string)
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(URL(string: "https://brew.sh")!)
        default: break
        }
    }

    private func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 0.8; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}

/// Menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private var handler: () -> Void = {}

    convenience init(_ title: String, key: String = "", mods: NSEvent.ModifierFlags = [],
                     state on: Bool = false, symbol: String? = nil, _ handler: @escaping () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: key)
        self.target = self
        self.handler = handler
        if !key.isEmpty { keyEquivalentModifierMask = mods }
        state = on ? .on : .off
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    @objc private func fire() { handler() }
}
