import AppKit
import ScreenCaptureKit

/// Builds capture targets. Shared by the terminal and menu bar front ends.
@MainActor
enum Targets {
    static let skippedApps: Set<String> = ["Window Server", "Dock", "Control Center", "Control Centre",
                                           "Notification Center", "Wallpaper", "pitchcam", "PitchCam"]

    static func display(_ d: SCDisplay, index: Int? = nil) throws -> CaptureTarget {
        guard let screen = Geo.screen(for: d.displayID) else { throw Failure("Display not found.") }
        let label = index.map { "Screen \($0) (\(screen.localizedName))" } ?? "Screen (\(screen.localizedName))"
        return CaptureTarget(display: d, screen: screen, rect: screen.frame, isFullDisplay: true, label: label)
    }

    static func candidateWindows(_ content: SCShareableContent) -> [SCWindow] {
        let me = getpid()
        return content.windows
            .filter { w in
                guard let app = w.owningApplication, app.processID != me else { return false }
                return w.windowLayer == 0 && w.isOnScreen && w.frame.width >= 200 && w.frame.height >= 150
                    && !skippedApps.contains(app.applicationName)
            }
            .sorted { ($0.owningApplication?.applicationName ?? "") < ($1.owningApplication?.applicationName ?? "") }
    }

    /// Records the window's area on screen (so the face bubble and click ripples stay in the video).
    static func window(_ w: SCWindow, displays: [SCDisplay]) throws -> CaptureTarget {
        if let pid = w.owningApplication?.processID {
            NSRunningApplication(processIdentifier: pid)?.activate()
        }
        let t = try region(Geo.flip(w.frame), displays: displays)
        return CaptureTarget(display: t.display, screen: t.screen, rect: t.rect, isFullDisplay: false,
                             label: "Window \(w.owningApplication?.applicationName ?? "")")
    }

    /// Drag-to-select. Returns nil when the person cancels.
    static func area(_ displays: [SCDisplay]) async throws -> CaptureTarget? {
        guard let (rect, screen) = await RegionSelector().select() else { return nil }
        let id = Geo.displayID(of: screen)
        guard let d = displays.first(where: { $0.displayID == id }) else { throw Failure("Display not found.") }
        let full = rect.equalTo(screen.frame)
        return CaptureTarget(display: d, screen: screen, rect: rect, isFullDisplay: full,
                             label: full ? "Screen (\(screen.localizedName))" : "Area \(Int(rect.width))×\(Int(rect.height))")
    }

    /// Cocoa-global rect → target on the screen containing its center, clamped to that screen.
    static func region(_ rect: CGRect, displays: [SCDisplay]) throws -> CaptureTarget {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(c) }) ?? NSScreen.main,
              let d = displays.first(where: { $0.displayID == Geo.displayID(of: screen) })
        else { throw Failure("That area is not on any screen.") }
        let clamped = rect.intersection(screen.frame).integral
        guard clamped.width >= 40, clamped.height >= 40 else { throw Failure("That area is too small or off-screen.") }
        return CaptureTarget(display: d, screen: screen, rect: clamped, isFullDisplay: false,
                             label: "Area \(Int(clamped.width))×\(Int(clamped.height))")
    }

    /// Fast, synchronous window list for menus (no ScreenCaptureKit round trip).
    struct QuickWindow {
        let id: CGWindowID
        let pid: pid_t
        let app: String
        let title: String
    }

    static func quickWindows() -> [QuickWindow] {
        let me = getpid()
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return info.compactMap { d -> QuickWindow? in
            guard let id = d[kCGWindowNumber as String] as? CGWindowID,
                  let pid = d[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  (d[kCGWindowLayer as String] as? Int) == 0,
                  let app = d[kCGWindowOwnerName as String] as? String, !skippedApps.contains(app),
                  let b = d[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width >= 200, r.height >= 150
            else { return nil }
            return QuickWindow(id: id, pid: pid, app: app, title: d[kCGWindowName as String] as? String ?? "")
        }
        .sorted { $0.app.localizedCaseInsensitiveCompare($1.app) == .orderedAscending }
    }
}
