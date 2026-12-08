import AppKit
import QuartzCore

/// Transparent, click-through layer over the screen that draws animated
/// ripples where you click. Recorded together with the screen.
@MainActor
final class ClickOverlay {
    private struct Surface { let window: NSWindow; let layer: CALayer; let frame: CGRect; let scale: CGFloat }
    private var surfaces: [Surface] = []
    private var monitors: [Any] = []
    private var holdDot: CAShapeLayer?

    private let leftColor = NSColor(srgbRed: 0.30, green: 0.56, blue: 1.0, alpha: 1)
    private let rightColor = NSColor(srgbRed: 1.0, green: 0.58, blue: 0.18, alpha: 1)

    init(screens: [NSScreen]) {
        for s in screens {
            let w = Overlay.window(frame: s.frame, level: Overlay.level(above: .statusBar, by: 1), clickThrough: true)
            surfaces.append(Surface(window: w, layer: w.contentView!.layer!, frame: s.frame, scale: s.backingScaleFactor))
        }
    }

    func start() {
        surfaces.forEach { $0.window.orderFrontRegardless() }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e.type) }
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e.type) }
            return e
        }) { monitors.append(l) }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        surfaces.forEach { $0.window.orderOut(nil) }
    }

    private func surface(at p: CGPoint) -> (Surface, CGPoint)? {
        guard let s = surfaces.first(where: { $0.frame.contains(p) }) else { return nil }
        return (s, CGPoint(x: p.x - s.frame.minX, y: p.y - s.frame.minY))
    }

    private func handle(_ type: NSEvent.EventType) {
        guard let (s, p) = surface(at: NSEvent.mouseLocation) else { return }
        switch type {
        case .leftMouseDown:
            ripple(at: p, on: s, color: leftColor)
            pressDot(at: p, on: s, color: leftColor)
        case .rightMouseDown:
            ripple(at: p, on: s, color: rightColor)
        case .leftMouseDragged:
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            holdDot?.position = p
            CATransaction.commit()
        case .leftMouseUp:
            releaseDot()
        default: break
        }
    }

    private func circle(_ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil)
    }

    private func ripple(at p: CGPoint, on s: Surface, color: NSColor) {
        for (i, (radius, width)) in [(CGFloat(38), CGFloat(3.5)), (CGFloat(24), CGFloat(2))].enumerated() {
            let ring = CAShapeLayer()
            ring.contentsScale = s.scale
            ring.path = circle(radius)
            ring.position = p
            ring.fillColor = color.withAlphaComponent(i == 0 ? 0.16 : 0).cgColor
            ring.strokeColor = color.cgColor
            ring.lineWidth = width
            ring.opacity = 0
            s.layer.addSublayer(ring)

            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.15
            scale.toValue = 1
            scale.timingFunction = Overlay.easeOut
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.95, 0.85, 0]
            fade.keyTimes = [0, 0.45, 1]
            let g = CAAnimationGroup()
            g.animations = [scale, fade]
            g.duration = 0.6
            g.beginTime = CACurrentMediaTime() + Double(i) * 0.07
            g.fillMode = .both
            g.isRemovedOnCompletion = false
            ring.add(g, forKey: "ripple")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { ring.removeFromSuperlayer() }
        }
    }

    private func pressDot(at p: CGPoint, on s: Surface, color: NSColor) {
        holdDot?.removeFromSuperlayer()
        let dot = CAShapeLayer()
        dot.contentsScale = s.scale
        dot.path = circle(13)
        dot.position = p
        dot.fillColor = color.withAlphaComponent(0.45).cgColor
        dot.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
        dot.lineWidth = 1.5
        s.layer.addSublayer(dot)
        dot.add(Overlay.spring("transform.scale", from: 0.4, to: 1, damping: 12, stiffness: 400), forKey: "in")
        holdDot = dot
    }

    private func releaseDot() {
        guard let dot = holdDot else { return }
        holdDot = nil
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.22)
        CATransaction.setAnimationTimingFunction(Overlay.easeOut)
        CATransaction.setCompletionBlock { dot.removeFromSuperlayer() }
        dot.transform = CATransform3DMakeScale(1.7, 1.7, 1)
        dot.opacity = 0
        CATransaction.commit()
    }
}
