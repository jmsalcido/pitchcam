import AppKit
import AVFoundation
import ScreenCaptureKit

/// Terminal front end: numbered menus, live status line, single-key controls.
@MainActor
final class AppController {
    let opts: Options
    private var session: RecordingSession?
    private var mic: AVCaptureDevice?
    private var statusTimer: Timer?
    private var sigint: DispatchSourceSignal?
    private var tick = 0

    init(options: Options) { opts = options }

    // MARK: - Flow

    func run() async {
        if opts.help { print(Options.usage); exit(0) }
        guard Compressor.tool("ffmpeg") != nil, Compressor.tool("ffprobe") != nil else {
            fail("ffmpeg is required:  brew install ffmpeg")
        }
        print("\n\(C.bold)\(C.red)●\(C.reset) \(C.bold)pitchcam\(C.reset) \(C.dim)— screen + face + voice recorder\(C.reset)")

        Permissions.ensureScreen()
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            fail("Could not read screens (\(error.localizedDescription)). Check Screen Recording permission for your terminal.")
        }
        if opts.list { printList(content); exit(0) }

        let target = await chooseTarget(content)
        mic = await chooseMic()
        let cam = await chooseCamera()

        let s = RecordingSession(target: target, mic: mic, camera: cam, settings: opts.settings)
        let (w, h) = s.outputSize
        print("")
        info("Recording", "\(target.label)  \(C.dim)→ \(w)×\(h) @ \(opts.fps) fps\(C.reset)")
        info("Mic", mic?.localizedName ?? "\(C.yellow)none\(C.reset)")
        info("Camera", cam.map { "\($0.localizedName)  \(C.dim)(drag bubble to move · double-click to resize)\(C.reset)" } ?? "none")
        info("Saving to", opts.outDir.path)

        s.onPauseRequest = { [weak self] in Task { await self?.togglePause() } }
        s.onStopRequest = { [weak self] in Task { await self?.stop() } }
        s.onError = { [weak self] err in
            Term.statusLine("  \(C.red)Recording error: \(err.localizedDescription)\(C.reset)\n")
            Task { await self?.stop() }
        }
        session = s

        if opts.countdown > 0 { print("\n  \(C.dim)Starting in \(opts.countdown)…\(C.reset)") }
        do { try await s.start() } catch { fail(error.localizedDescription) }
        for w in s.warnings { print("  \(C.yellow)\(w)\(C.reset)") }

        // Terminal controls
        print("")
        Term.enableRaw()
        Term.readKeys { [weak self] key in
            MainActor.assumeIsolated { self?.handleKey(key) }
        }
        signal(SIGINT, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        src.setEventHandler { [weak self] in Task { await self?.stop() } }
        src.resume()
        sigint = src

        statusTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.render() }
        }
    }

    // MARK: - Controls

    private func handleKey(_ k: UInt8) {
        switch k {
        case 32, UInt8(ascii: "p"): Task { await togglePause() }
        case UInt8(ascii: "q"), UInt8(ascii: "s"), 10, 13: Task { await stop() }
        case UInt8(ascii: "r"): Task { await restart() }
        default: break
        }
    }

    private func togglePause() async {
        do { try await session?.togglePause() } catch {
            Term.statusLine("  \(C.red)Could not resume: \(error.localizedDescription)\(C.reset)\n")
        }
        render()
    }

    private func restart() async {
        guard let s = session, s.isRecording else { return }
        Term.statusLine("  \(C.yellow)↺ Restarting…\(C.reset)")
        do { try await s.restart() } catch { fail("Could not restart: \(error.localizedDescription)") }
    }

    private func stop() async {
        guard let s = session, s.isRecording else { return }
        statusTimer?.invalidate()
        render(final: true)
        let segs = await s.finishRecording()
        Term.restore()
        print("\n")
        if segs.isEmpty { fail("Nothing was recorded.") }

        let result: SaveResult
        do {
            result = try await s.save(segments: segs) { p in
                let width = 30, filled = Int(p * Double(width))
                let bar = String(repeating: "█", count: filled) + String(repeating: "░", count: width - filled)
                Term.statusLine("  \(C.cyan)Compressing\(C.reset) \(bar) \(Int(p * 100))%")
            }
        } catch {
            print("\n")
            fail(error.localizedDescription)
        }
        print("")
        let fmt = ByteCountFormatter()
        fmt.countStyle = .file
        print("\n  \(C.green)✓ Saved\(C.reset)  \(C.bold)\(result.url.path)\(C.reset)")
        info("Length", formatTime(result.duration))
        info("Size", "\(fmt.string(fromByteCount: Int64(result.bytes)))  \(C.dim)(raw \(fmt.string(fromByteCount: Int64(result.rawBytes))), encoded in \(result.encodeSeconds)s)\(C.reset)")
        print("")
        NSWorkspace.shared.activateFileViewerSelecting([result.url])
        exit(0)
    }

    private func render(final: Bool = false) {
        guard let s = session else { return }
        tick += 1
        let level = s.meterLevel()
        let t = formatTime(s.elapsed)

        let meter: String
        if mic == nil {
            meter = "\(C.dim)no mic\(C.reset)"
        } else {
            let n = 12, filled = Int((level * Float(n)).rounded())
            var str = ""
            for i in 0..<n {
                let color = i < 8 ? C.green : (i < 10 ? C.yellow : C.red)
                str += i < filled ? "\(color)▮\(C.reset)" : "\(C.dim)▯\(C.reset)"
            }
            meter = str
        }
        let state: String
        if final {
            state = "\(C.green)■\(C.reset) \(C.bold)STOPPED\(C.reset)"
        } else if s.paused {
            state = "\(C.yellow)❚❚ PAUSED\(C.reset)"
        } else {
            state = ((tick / 5) % 2 == 0 ? "\(C.red)●\(C.reset)" : " ") + " \(C.bold)REC\(C.reset)"
        }
        let keys = final ? "" : "   \(C.dim)space\(C.reset) pause  \(C.dim)r\(C.reset) restart  \(C.dim)q\(C.reset) stop"
        Term.statusLine("  \(state)  \(C.bold)\(t)\(C.reset)   🎙 \(meter)\(keys)")
    }

    // MARK: - Pickers

    private func must<T>(_ f: () throws -> T) -> T {
        do { return try f() } catch { fail(error.localizedDescription) }
    }

    private func chooseTarget(_ content: SCShareableContent) async -> CaptureTarget {
        let displays = content.displays
        guard !displays.isEmpty else { fail("No displays found.") }

        if let r = opts.region { return must { try Targets.region(Geo.flip(r), displays: displays) } }
        if let n = opts.screenIndex {
            guard n >= 1, n <= displays.count else { fail("--screen must be 1…\(displays.count)") }
            return must { try Targets.display(displays[n - 1], index: n) }
        }
        if let q = opts.window {
            let wins = Targets.candidateWindows(content)
            guard let w = wins.first(where: {
                ($0.title ?? "").localizedCaseInsensitiveContains(q)
                    || ($0.owningApplication?.applicationName ?? "").localizedCaseInsensitiveContains(q)
            }) else { fail("No window matching \"\(q)\". Try --list.") }
            return must { try Targets.window(w, displays: displays) }
        }
        if opts.area { return await areaTarget(displays) }

        let mode = Term.menu("🖥  What do you want to record?", [
            "Entire screen",
            "A window",
            "Select an area  \(C.dim)(drag on screen)\(C.reset)",
        ])
        switch mode {
        case 0:
            if displays.count == 1 { return must { try Targets.display(displays[0], index: 1) } }
            let i = Term.menu("Which screen?", displays.enumerated().map { displayLabel($1, index: $0 + 1) })
            return must { try Targets.display(displays[i], index: i + 1) }
        case 1:
            let wins = Targets.candidateWindows(content)
            guard !wins.isEmpty else { fail("No windows found.") }
            let i = Term.menu("Which window?", wins.map(windowLabel))
            return must { try Targets.window(wins[i], displays: displays) }
        default:
            return await areaTarget(displays)
        }
    }

    private func areaTarget(_ displays: [SCDisplay]) async -> CaptureTarget {
        print("\n  \(C.cyan)Drag on screen to select the area.\(C.reset) \(C.dim)Enter / double-click to confirm · Esc to cancel\(C.reset)")
        do {
            guard let t = try await Targets.area(displays) else { fail("Cancelled.") }
            return t
        } catch { fail(error.localizedDescription) }
    }

    private func displayLabel(_ d: SCDisplay, index: Int) -> String {
        let s = Geo.screen(for: d.displayID)
        let main = d.displayID == CGMainDisplayID() ? "  \(C.dim)(main)\(C.reset)" : ""
        let scale = s?.backingScaleFactor ?? 1
        return "Screen \(index) — \(s?.localizedName ?? "Display") \(Int(CGFloat(d.width) * scale))×\(Int(CGFloat(d.height) * scale))\(main)"
    }

    private func windowLabel(_ w: SCWindow) -> String {
        let app = w.owningApplication?.applicationName ?? "?"
        let title = (w.title ?? "").isEmpty ? "" : " — \(w.title!.prefix(60))"
        return "\(C.bold)\(app)\(C.reset)\(title)  \(C.dim)\(Int(w.frame.width))×\(Int(w.frame.height))\(C.reset)"
    }

    private func chooseMic() async -> AVCaptureDevice? {
        let mics = Devices.microphones()
        var chosen: AVCaptureDevice?
        if let q = opts.mic {
            chosen = Devices.match(q, in: mics, kind: "microphone")
        } else if mics.isEmpty {
            print("  \(C.yellow)No microphones found — recording without voice.\(C.reset)")
        } else {
            let def = AVCaptureDevice.default(for: .audio)
            let items = mics.map { $0.localizedName + ($0.uniqueID == def?.uniqueID ? "  \(C.dim)(system default)\(C.reset)" : "") }
                + ["\(C.dim)No microphone\(C.reset)"]
            let i = Term.menu("🎙  Microphone", items, defaultIndex: mics.firstIndex { $0.uniqueID == def?.uniqueID } ?? 0)
            chosen = i < mics.count ? mics[i] : nil
        }
        if chosen != nil, !(await Permissions.ensure(.audio)) {
            fail("Microphone permission denied. System Settings → Privacy & Security → Microphone → enable your terminal app.")
        }
        return chosen
    }

    private func chooseCamera() async -> AVCaptureDevice? {
        let cams = Devices.cameras()
        var chosen: AVCaptureDevice?
        if let q = opts.cam {
            chosen = Devices.match(q, in: cams, kind: "camera")
        } else if !cams.isEmpty {
            let items = cams.map { c in
                c.localizedName + (c.isSuspended ? "  \(C.yellow)(off — lid closed?)\(C.reset)"
                    : Devices.isVirtual(c) ? "  \(C.dim)(virtual)\(C.reset)" : "")
            } + ["\(C.dim)No camera (screen only)\(C.reset)"]
            let def = Devices.bestCamera(cams).flatMap { b in cams.firstIndex { $0.uniqueID == b.uniqueID } } ?? cams.count
            let i = Term.menu("📷  Camera bubble", items, defaultIndex: def)
            chosen = i < cams.count ? cams[i] : nil
            if let c = chosen, c.isSuspended {
                print("  \(C.yellow)⚠ \(c.localizedName) is off right now (lid closed?). The bubble will stay dark.\(C.reset)")
            }
        }
        if chosen != nil, !(await Permissions.ensure(.video)) {
            fail("Camera permission denied. System Settings → Privacy & Security → Camera → enable your terminal app.")
        }
        return chosen
    }

    private func printList(_ content: SCShareableContent) {
        print("\n\(C.bold)Screens\(C.reset)  \(C.dim)(--screen N)\(C.reset)")
        for (i, d) in content.displays.enumerated() { print("  \(i + 1)) \(displayLabel(d, index: i + 1))") }
        print("\n\(C.bold)Windows\(C.reset)  \(C.dim)(--window TEXT)\(C.reset)")
        for w in Targets.candidateWindows(content).prefix(40) { print("  • \(windowLabel(w))") }
        print("\n\(C.bold)Microphones\(C.reset)  \(C.dim)(--mic N|NAME|none)\(C.reset)")
        let def = AVCaptureDevice.default(for: .audio)?.uniqueID
        for (i, m) in Devices.microphones().enumerated() {
            print("  \(i + 1)) \(m.localizedName)\(m.uniqueID == def ? "  \(C.dim)(default)\(C.reset)" : "")")
        }
        print("\n\(C.bold)Cameras\(C.reset)  \(C.dim)(--cam N|NAME|none)\(C.reset)")
        for (i, c) in Devices.cameras().enumerated() { print("  \(i + 1)) \(c.localizedName)") }
        print("")
    }
}
