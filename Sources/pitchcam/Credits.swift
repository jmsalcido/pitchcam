import AppKit

/// Credits for the third-party software PitchCam runs (FFmpeg and x264),
/// shown in the About panel and in `--help`.
enum Credits {
    static let summary = "PitchCam uses FFmpeg and x264 to encode recordings. Both are free software "
        + "licensed under the GNU General Public License, version 2 or later."
    static let ffmpegURL = URL(string: "https://ffmpeg.org")!
    static let x264URL = URL(string: "https://www.videolan.org/developers/x264.html")!

    /// The license file make-dmg copies into the app next to the bundled ffmpeg.
    /// nil for builds that use Homebrew's ffmpeg.
    static var licenseFile: URL? { Bundle.main.url(forResource: "ffmpeg-LICENSE", withExtension: "txt") }

    /// "FFmpeg 9.1", "x264 r3222" — read from the bundled license so they match the build.
    static var bundledVersions: [String] {
        guard let file = licenseFile, let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline)
            .filter { $0.hasPrefix("FFmpeg ") || $0.hasPrefix("x264 ") }
            .compactMap { $0.components(separatedBy: " — ").first }
    }

    /// Plain-text credits for the terminal.
    static var plain: String {
        let versions = bundledVersions
        var lines = [summary]
        if !versions.isEmpty { lines.append("Bundled: \(versions.joined(separator: ", ")).") }
        lines.append("FFmpeg: \(ffmpegURL.absoluteString)    x264: \(x264URL.absoluteString)")
        return lines.joined(separator: "\n")
    }

    /// Rich credits for the standard About panel, with links.
    static var attributed: NSAttributedString {
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        let base: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: center,
                                                    .foregroundColor: NSColor.labelColor]
        let s = NSMutableAttributedString(string: summary + "\n\n", attributes: base)
        func link(_ title: String, _ url: URL) {
            var a = base
            a[.link] = url
            s.append(NSAttributedString(string: title, attributes: a))
        }
        let versions = bundledVersions
        link(versions.first { $0.hasPrefix("FFmpeg") } ?? "FFmpeg", ffmpegURL)
        s.append(NSAttributedString(string: "  ·  ", attributes: base))
        link(versions.first { $0.hasPrefix("x264") } ?? "x264", x264URL)
        if let file = licenseFile {
            s.append(NSAttributedString(string: "  ·  ", attributes: base))
            link("License & Source", file)
        }
        return s
    }

    @MainActor static func showAboutPanel() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "PitchCam", .credits: attributed])
    }
}
