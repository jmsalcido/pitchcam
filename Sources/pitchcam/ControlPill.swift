import AppKit
import QuartzCore

/// Small floating pill (timer, pause, stop). Excluded from the recording.
@MainActor
final class ControlPill: NSObject {
    let window: NSWindow
    var onPause: (() -> Void)?
    var onStop: (() -> Void)?

    private let target: CGRect
    private let timeLabel = NSTextField(labelWithString: "00:00")
    private let dot = NSView()
    private let pauseButton = FirstMouseButton()
    private let stopButton = FirstMouseButton()

    init(screen: NSScreen) {
        let size = CGSize(width: 196, height: 46)
        let vf = screen.visibleFrame
        target = CGRect(x: vf.midX - size.width / 2, y: vf.maxY - size.height - 14,
                        width: size.width, height: size.height)
        window = Overlay.window(frame: target, level: Overlay.level(above: .statusBar, by: 2),
                                clickThrough: false, panel: true)
        super.init()

        let fx = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
        fx.material = .hudWindow
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.appearance = NSAppearance(named: .vibrantDark)
        fx.maskImage = Self.roundedMask(radius: size.height / 2)
        window.contentView = fx

        dot.frame = CGRect(x: 18, y: (size.height - 10) / 2, width: 10, height: 10)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 5
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        fx.addSubview(dot)
        pulse(true)

        timeLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        timeLabel.textColor = .white
        timeLabel.frame = CGRect(x: 36, y: (size.height - 20) / 2, width: 70, height: 20)
        fx.addSubview(timeLabel)

        configure(pauseButton, symbol: "pause.fill", tint: .white, x: size.width - 86, action: #selector(pauseTapped))
        configure(stopButton, symbol: "stop.fill", tint: .systemRed, x: size.width - 46, action: #selector(stopTapped))
        fx.addSubview(pauseButton)
        fx.addSubview(stopButton)
    }

    private func configure(_ b: NSButton, symbol: String, tint: NSColor, x: CGFloat, action: Selector) {
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: symbol)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .bold))
        b.isBordered = false
        b.contentTintColor = tint
        b.imagePosition = .imageOnly
        b.target = self
        b.action = action
        b.frame = CGRect(x: x, y: 7, width: 32, height: 32)
    }

    @objc private func pauseTapped() { onPause?() }
    @objc private func stopTapped() { onStop?() }

    private func pulse(_ on: Bool) {
        guard let l = dot.layer else { return }
        l.removeAnimation(forKey: "pulse")
        guard on else { return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 1
        a.toValue = 0.25
        a.duration = 0.8
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        l.add(a, forKey: "pulse")
    }

    func show() {
        window.setFrame(target.offsetBy(dx: 0, dy: 70), display: false)
        window.alphaValue = 0
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.5
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.2, 0.3, 1)
            window.animator().setFrame(target, display: true)
            window.animator().alphaValue = 1
        }
    }

    func hide() {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            window.animator().setFrame(target.offsetBy(dx: 0, dy: 70), display: true)
            window.animator().alphaValue = 0
        }, completionHandler: { [window] in window.orderOut(nil) })
    }

    private var wasPaused = false
    func update(time: String, paused: Bool) {
        timeLabel.stringValue = time
        if paused != wasPaused {
            wasPaused = paused
            pulse(!paused)
            dot.layer?.backgroundColor = (paused ? NSColor.systemYellow : NSColor.systemRed).cgColor
            pauseButton.image = NSImage(systemSymbolName: paused ? "play.fill" : "pause.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .bold))
        }
    }

    private static func roundedMask(radius r: CGFloat) -> NSImage {
        let img = NSImage(size: NSSize(width: r * 2 + 1, height: r * 2 + 1), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        img.resizingMode = .stretch
        return img
    }
}
