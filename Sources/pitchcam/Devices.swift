import AppKit
import AVFoundation
import ScreenCaptureKit

enum Devices {
    static func microphones() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio, position: .unspecified
        ).devices
    }

    static func cameras() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified
        ).devices
    }

    static func isVirtual(_ d: AVCaptureDevice) -> Bool {
        let n = d.localizedName.lowercased()
        return n.contains("virtual") || n.contains("obs") || n.contains("snap camera")
    }

    /// The camera that will most likely show a face: macOS' preferred one if usable,
    /// else a real (non-virtual) camera that isn't suspended (lid closed).
    static func bestCamera(_ cams: [AVCaptureDevice]) -> AVCaptureDevice? {
        if let p = AVCaptureDevice.systemPreferredCamera, !p.isSuspended, !isVirtual(p),
           cams.contains(where: { $0.uniqueID == p.uniqueID }) { return p }
        return cams.first { !$0.isSuspended && !isVirtual($0) }
            ?? cams.first { !$0.isSuspended }
    }

    /// Pick by "none", 1-based number, or case-insensitive name fragment.
    static func match(_ query: String, in devices: [AVCaptureDevice], kind: String) -> AVCaptureDevice? {
        if query.lowercased() == "none" { return nil }
        if let n = Int(query), n >= 1, n <= devices.count { return devices[n - 1] }
        if let d = devices.first(where: { $0.localizedName.localizedCaseInsensitiveContains(query) }) { return d }
        fail("No \(kind) matching \"\(query)\". Run with --list to see them.")
    }
}

enum Permissions {
    static func ensureScreen() {
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            fail("""
            Screen Recording permission is needed.
              System Settings → Privacy & Security → Screen & System Audio Recording
              → enable your terminal app (Terminal / iTerm / Ghostty…), then quit & reopen it.
            """)
        }
    }

    static func ensure(_ type: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: type)
        default: return false
        }
    }
}

enum Geo {
    /// Height of the primary (menu-bar) screen; used to flip between Cocoa (bottom-left) and CG (top-left).
    @MainActor static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// Cocoa global ⇄ CG global (the transform is its own inverse).
    @MainActor static func flip(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    @MainActor static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    @MainActor static func screen(for id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { displayID(of: $0) == id }
    }

    static func even(_ v: CGFloat) -> Int { max(2, Int(v.rounded()) & ~1) }
}

/// What we capture: a rect (Cocoa global points) on one display.
struct CaptureTarget {
    let display: SCDisplay
    let screen: NSScreen
    let rect: CGRect
    let isFullDisplay: Bool
    let label: String

    /// Rect relative to the display, top-left origin, in points (for SCStreamConfiguration.sourceRect).
    @MainActor var sourceRect: CGRect {
        let cg = Geo.flip(rect)
        return CGRect(x: cg.minX - display.frame.minX, y: cg.minY - display.frame.minY,
                      width: cg.width, height: cg.height)
    }

    /// Output pixel size: retina pixels, capped to maxWidth, even numbers.
    @MainActor func outputSize(maxWidth: Int) -> (Int, Int) {
        let scale = screen.backingScaleFactor
        let pxW = rect.width * scale, pxH = rect.height * scale
        let k = min(1, CGFloat(maxWidth) / pxW)
        return (Geo.even(pxW * k), Geo.even(pxH * k))
    }
}
