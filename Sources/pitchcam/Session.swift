import AppKit
import AVFoundation
import ScreenCaptureKit

struct RecordSettings {
    var outDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Movies/pitchcam")
    var fps = 60
    var maxWidth = 3840
    var crf = 20
    var preset = "slow"
    var keepRaw = false
    var systemAudio = false
    var countdown = 3
    var bubble: CGFloat = 220
    var corner: Corner = .bl
}

struct SaveResult {
    let url: URL
    let duration: Double
    let bytes: Int
    let rawBytes: Int
    let encodeSeconds: Int
}

/// One recording: on-screen chrome (bubble, click ripples, control pill), the
/// capture itself, pause/restart, and the final encode. No UI policy here —
/// the terminal and menu bar front ends both drive it.
@MainActor
final class RecordingSession {
    let target: CaptureTarget
    let mic: AVCaptureDevice?
    let camera: AVCaptureDevice?
    let settings: RecordSettings

    /// The pill's buttons ask; the owner decides.
    var onPauseRequest: (() -> Void)?
    var onStopRequest: (() -> Void)?
    /// Capture failed mid-recording. The owner should stop and save what exists.
    var onError: ((Error) -> Void)?

    private(set) var warnings: [String] = []
    private(set) var paused = false
    private(set) var stopping = false
    var isRecording: Bool { recorder != nil && !stopping }

    private var recorder: Recorder?
    private var bubble: CameraBubble?
    private var clicks: ClickOverlay?
    private var pill: ControlPill?
    private var pillTimer: Timer?
    private let workDir: URL
    private var busy = false
    private var cancelled = false
    private var accumulated: TimeInterval = 0
    private var segmentStart: Date?
    private var level: Float = 0

    var elapsed: TimeInterval { accumulated + (segmentStart.map { Date().timeIntervalSince($0) } ?? 0) }
    var outputSize: (Int, Int) { target.outputSize(maxWidth: settings.maxWidth) }

    init(target: CaptureTarget, mic: AVCaptureDevice?, camera: AVCaptureDevice?, settings: RecordSettings) {
        self.target = target
        self.mic = mic
        self.camera = camera
        self.settings = settings
        workDir = FileManager.default.temporaryDirectory.appendingPathComponent("pitchcam-\(UUID().uuidString)")
    }

    // MARK: - Start

    /// Shows the chrome, runs the countdown and starts capturing.
    /// Throws CancellationError if `discard()` was called during the countdown.
    func start() async throws {
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        if let camera {
            let d = settings.bubble, m: CGFloat = 32, r = target.rect, c = settings.corner
            let x = c == .bl || c == .tl ? r.minX + m + d / 2 : r.maxX - m - d / 2
            let y = c == .bl || c == .br ? r.minY + m + d / 2 : r.maxY - m - d / 2
            do {
                bubble = try CameraBubble(device: camera, diameter: d, center: CGPoint(x: x, y: y))
                bubble?.show()
            } catch {
                warnings.append("Camera unavailable: \(error.localizedDescription)")
            }
        }
        clicks = ClickOverlay(screens: [target.screen])
        clicks?.start()

        let pill = ControlPill(screen: target.screen)
        pill.onPause = { [weak self] in self?.onPauseRequest?() }
        pill.onStop = { [weak self] in self?.onStopRequest?() }
        pill.show()
        self.pill = pill
        pillTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pill?.update(time: formatTime(self.elapsed), paused: self.paused)
            }
        }

        if settings.countdown > 0 {
            await Countdown.run(seconds: settings.countdown, centeredIn: target.rect, scale: target.screen.backingScaleFactor)
        }
        if cancelled {
            await teardown()
            try? FileManager.default.removeItem(at: workDir)
            throw CancellationError()
        }

        // Exclude our control pill from the capture; bubble + click ripples stay in.
        let filter = await makeFilter(excluding: [pill.window])
        let (w, h) = outputSize
        let rec = Recorder(config: .init(width: w, height: h,
                                         sourceRect: target.isFullDisplay ? nil : target.sourceRect,
                                         fps: settings.fps, micID: mic?.uniqueID, systemAudio: settings.systemAudio),
                           workDir: workDir)
        rec.onError = { [weak self] err in
            guard let self, !self.stopping else { return }
            self.onError?(err)
        }
        do {
            try await rec.start(filter: filter)
        } catch {
            await teardown()
            try? FileManager.default.removeItem(at: workDir)
            throw Failure("Could not start recording: \(error.localizedDescription)")
        }
        recorder = rec
        segmentStart = Date()
    }

    private func makeFilter(excluding windows: [NSWindow]) async -> SCContentFilter {
        let ids = Set(windows.map { CGWindowID($0.windowNumber) })
        var excluded: [SCWindow] = []
        var display = target.display
        for _ in 0..<15 {
            if let c = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) {
                excluded = c.windows.filter { ids.contains($0.windowID) }
                display = c.displays.first { $0.displayID == target.display.displayID } ?? display
                if excluded.count == ids.count { break }
            }
            await sleep(seconds: 0.1)
        }
        return SCContentFilter(display: display, excludingWindows: excluded)
    }

    // MARK: - Controls

    func togglePause() async throws {
        guard let rec = recorder, !busy, !stopping else { return }
        busy = true
        defer { busy = false }
        if paused {
            try rec.beginSegment()
            segmentStart = Date()
            paused = false
        } else {
            accumulated = elapsed
            segmentStart = nil
            paused = true
            await rec.endSegment()
        }
    }

    /// Throws away everything so far, counts down again, keeps recording.
    func restart() async throws {
        guard let rec = recorder, !busy, !stopping else { return }
        busy = true
        defer { busy = false }
        segmentStart = nil
        paused = true
        await rec.endSegment()
        rec.discardSegments()
        accumulated = 0
        await Countdown.run(seconds: max(settings.countdown, 3), centeredIn: target.rect, scale: target.screen.backingScaleFactor)
        try rec.beginSegment()
        segmentStart = Date()
        paused = false
    }

    /// Mic level 0…1 with a gentle fall-off; call ~10×/s.
    func meterLevel() -> Float {
        guard let r = recorder else { return 0 }
        let p = r.takePeak()
        let db = p > 0 ? 20 * log10(p) : -100
        level = max(Float(max(0, min(1, (db + 66) / 60))), level * 0.82)
        return level
    }

    // MARK: - Finish

    /// Stops capturing, hides the chrome and returns the segments worth saving.
    func finishRecording() async -> [URL] {
        guard let rec = recorder, !stopping else { return [] }
        while busy { await sleep(seconds: 0.05) }
        stopping = true
        accumulated = elapsed
        segmentStart = nil
        await rec.finish()
        await teardown()
        return rec.usableSegments()
    }

    /// Cancels during the countdown, or stops and deletes the recording.
    func discard() async {
        cancelled = true
        guard let rec = recorder else { return }  // still counting down: start() cleans up
        if !stopping {
            stopping = true
            segmentStart = nil
            while busy { await sleep(seconds: 0.05) }
            await rec.finish()
            await teardown()
        }
        try? FileManager.default.removeItem(at: workDir)
    }

    func save(segments: [URL], progress: @escaping @Sendable (Double) -> Void) async throws -> SaveResult {
        let fm = FileManager.default
        try? fm.createDirectory(at: settings.outDir, withIntermediateDirectories: true)
        let out = nextOutputURL()
        let rawBytes = segments.reduce(0) { $0 + fileSize($1) }
        let started = Date()
        do {
            try await Compressor.compress(segments: segments, to: out, workDir: workDir, fps: settings.fps,
                                          crf: settings.crf, preset: settings.preset, progress: progress)
        } catch {
            let keep = settings.outDir.appendingPathComponent(out.deletingPathExtension().lastPathComponent + "-raw")
            try? fm.moveItem(at: workDir, to: keep)
            throw Failure("\(error.localizedDescription)\nRaw recording kept at: \(keep.path)")
        }
        if settings.keepRaw {
            let rawDir = settings.outDir.appendingPathComponent(out.deletingPathExtension().lastPathComponent + "-raw")
            try? fm.createDirectory(at: rawDir, withIntermediateDirectories: true)
            for s in segments { try? fm.moveItem(at: s, to: rawDir.appendingPathComponent(s.lastPathComponent)) }
        }
        try? fm.removeItem(at: workDir)
        let duration = await Compressor.duration(out)
        return SaveResult(url: out, duration: duration, bytes: fileSize(out), rawBytes: rawBytes,
                          encodeSeconds: Int(Date().timeIntervalSince(started)))
    }

    private func teardown() async {
        pillTimer?.invalidate()
        pillTimer = nil
        clicks?.stop()
        pill?.hide()
        await bubble?.hide()
    }

    private func nextOutputURL() -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmm"
        let base = "pitch-\(f.string(from: Date()))"
        var url = settings.outDir.appendingPathComponent("\(base).mp4")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = settings.outDir.appendingPathComponent("\(base)-\(n).mp4")
            n += 1
        }
        return url
    }
}

func fileSize(_ url: URL) -> Int {
    (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
}
