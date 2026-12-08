import Foundation

/// Final pass: joins segments and encodes a compact, universally playable
/// H.264 + AAC MP4 with normalized voice loudness.
enum Compressor {
    static func tool(_ name: String) -> String? {
        for dir in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] {
            let p = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    @discardableResult
    static func capture(_ exe: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static func duration(_ url: URL) -> Double {
        guard let ffprobe = tool("ffprobe") else { return 0 }
        let s = capture(ffprobe, ["-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", url.path])
        return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    static func audioTrackCount(_ url: URL) -> Int {
        guard let ffprobe = tool("ffprobe") else { return 0 }
        let s = capture(ffprobe, ["-v", "error", "-select_streams", "a", "-show_entries", "stream=index", "-of", "csv=p=0", url.path])
        return s.split(whereSeparator: \.isNewline).count
    }

    static func compress(segments: [URL], to output: URL, workDir: URL, fps: Int, crf: Int, preset: String,
                         progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let ffmpeg = tool("ffmpeg") else { throw Failure("ffmpeg not found (brew install ffmpeg)") }
        let total = max(0.1, segments.map(duration).reduce(0, +))
        let audioTracks = audioTrackCount(segments[0])

        var args = ["-y", "-hide_banner", "-loglevel", "error", "-nostats", "-progress", "pipe:1"]
        if segments.count == 1 {
            args += ["-i", segments[0].path]
        } else {
            let list = workDir.appendingPathComponent("concat.txt")
            let body = segments.map { "file '\($0.path.replacingOccurrences(of: "'", with: "'\\''"))'" }.joined(separator: "\n")
            try body.write(to: list, atomically: true, encoding: .utf8)
            args += ["-f", "concat", "-safe", "0", "-i", list.path]
        }

        args += ["-map", "0:v:0",
                 "-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2:flags=lanczos,format=yuv420p",
                 "-fps_mode", "cfr", "-r", "\(fps)",
                 "-c:v", "libx264", "-preset", preset, "-crf", "\(crf)",
                 "-profile:v", "high", "-g", "\(fps * 4)"]

        let loudnorm = "loudnorm=I=-16:TP=-1.5:LRA=11"
        switch audioTracks {
        case 0:
            args += ["-an"]
        case 1:
            args += ["-map", "0:a:0", "-af", loudnorm]
        default:
            args += ["-filter_complex", "[0:a:0][0:a:1]amix=inputs=2:duration=longest:normalize=0,\(loudnorm)[aout]",
                     "-map", "[aout]"]
        }
        if audioTracks > 0 { args += ["-c:a", "aac", "-b:a", "160k", "-ar", "48000"] }
        args += ["-movflags", "+faststart", output.path]

        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffmpeg)
        p.arguments = args
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        p.standardInput = FileHandle.nullDevice

        outPipe.fileHandleForReading.readabilityHandler = { h in
            let text = String(decoding: h.availableData, as: UTF8.self)
            for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("out_time_us=") {
                if let us = Double(line.dropFirst("out_time_us=".count)) {
                    progress(min(1, us / 1_000_000 / total))
                }
            }
        }

        let status: Int32 = try await withCheckedThrowingContinuation { c in
            p.terminationHandler = { c.resume(returning: $0.terminationStatus) }
            do { try p.run() } catch { c.resume(throwing: error) }
        }
        outPipe.fileHandleForReading.readabilityHandler = nil
        if status != 0 {
            let err = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw Failure("ffmpeg failed (\(status)):\n\(err)")
        }
        progress(1)
    }
}

struct Failure: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}
