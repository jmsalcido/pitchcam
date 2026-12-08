import AppKit
import QuartzCore

/// Shared helpers for the overlay windows and layers.
@MainActor
enum Overlay {
    static func window(frame: CGRect, level: NSWindow.Level, clickThrough: Bool, panel: Bool = false) -> NSWindow {
        let w: NSWindow = panel
            ? NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            : KeyableWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.setFrame(frame, display: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = level
        w.ignoresMouseEvents = clickThrough
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        if let p = w as? NSPanel {
            p.hidesOnDeactivate = false
            p.becomesKeyOnlyIfNeeded = true
            p.isFloatingPanel = true
        }
        let v = NSView(frame: CGRect(origin: .zero, size: frame.size))
        v.wantsLayer = true
        w.contentView = v
        return w
    }

    static func level(above base: NSWindow.Level, by n: Int) -> NSWindow.Level {
        NSWindow.Level(rawValue: base.rawValue + n)
    }

    static func text(_ s: String, font: NSFont, color: NSColor = .white, scale: CGFloat) -> CATextLayer {
        let t = CATextLayer()
        t.string = s
        t.font = font
        t.fontSize = font.pointSize
        t.foregroundColor = color.cgColor
        t.alignmentMode = .center
        t.contentsScale = scale
        t.truncationMode = .none
        return t
    }

    static func size(of s: String, font: NSFont) -> CGSize {
        (s as NSString).size(withAttributes: [.font: font])
    }

    static func rounded(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        if let d = base.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: d, size: size) { return f }
        return base
    }

    static func spring(_ keyPath: String, from: Any, to: Any, damping: CGFloat = 14, stiffness: CGFloat = 220) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: keyPath)
        a.fromValue = from
        a.toValue = to
        a.damping = damping
        a.stiffness = stiffness
        a.mass = 1
        a.duration = a.settlingDuration
        return a
    }

    static let easeOut = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)

    static func fade(_ w: NSWindow, to alpha: CGFloat, duration: TimeInterval = 0.2) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = duration
                w.animator().alphaValue = alpha
            }, completionHandler: { c.resume() })
        }
    }
}

final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

func sleep(seconds: Double) async {
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
}
