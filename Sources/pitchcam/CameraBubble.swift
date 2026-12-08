import AppKit
@preconcurrency import AVFoundation
import QuartzCore

/// Floating circular webcam preview. It is a real window on screen, so the
/// screen capture records it exactly as you see it.
@MainActor
final class CameraBubble {
    let window: NSWindow
    private let session = AVCaptureSession()
    private let preview: AVCaptureVideoPreviewLayer
    private let container = CALayer()
    private let shadow = CALayer()
    private let clip = CALayer()
    private let ring = CALayer()
    private var diameter: CGFloat
    private let pad: CGFloat = 26
    private let sizes: [CGFloat] = [160, 220, 300, 400]

    init(device: AVCaptureDevice, diameter: CGFloat, center: CGPoint) throws {
        self.diameter = diameter
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        if session.canAddInput(input) { session.addInput(input) }
        session.commitConfiguration()

        preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        if let c = preview.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = true
        }

        let side = diameter + pad * 2
        let frame = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        window = Overlay.window(frame: frame, level: .statusBar, clickThrough: false, panel: true)

        let view = BubbleView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        window.contentView = view

        let scale = window.screen?.backingScaleFactor ?? 2
        shadow.backgroundColor = NSColor.black.cgColor
        shadow.shadowColor = NSColor.black.cgColor
        shadow.shadowOpacity = 0.4
        shadow.shadowRadius = 16
        shadow.shadowOffset = CGSize(width: 0, height: -5)
        clip.masksToBounds = true
        clip.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
        clip.addSublayer(preview)
        ring.borderColor = NSColor.white.withAlphaComponent(0.95).cgColor
        ring.borderWidth = 3.5
        [container, shadow, clip, ring].forEach { $0.contentsScale = scale }
        container.addSublayer(shadow)
        container.addSublayer(clip)
        container.addSublayer(ring)
        view.layer!.addSublayer(container)
        layout()

        view.onDoubleClick = { [weak self] in self?.cycleSize() }
    }

    private func layout() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let side = diameter + pad * 2
        container.frame = CGRect(x: 0, y: 0, width: side, height: side)
        let circle = CGRect(x: pad, y: pad, width: diameter, height: diameter)
        for l in [shadow, clip, ring] {
            l.frame = circle
            l.cornerRadius = diameter / 2
        }
        shadow.shadowPath = CGPath(ellipseIn: shadow.bounds, transform: nil)
        preview.frame = clip.bounds
        CATransaction.commit()
    }

    func show() {
        let s = session
        DispatchQueue.global(qos: .userInitiated).async { s.startRunning() }
        window.orderFrontRegardless()
        let pop = Overlay.spring("transform.scale", from: 0.3, to: 1, damping: 11, stiffness: 180)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.25
        container.add(pop, forKey: "pop")
        container.add(fade, forKey: "fade")
    }

    func hide() async {
        CATransaction.begin()
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.toValue = 0.5
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.toValue = 0
        let g = CAAnimationGroup()
        g.animations = [shrink, fade]
        g.duration = 0.25
        g.timingFunction = CAMediaTimingFunction(name: .easeIn)
        g.fillMode = .forwards
        g.isRemovedOnCompletion = false
        container.add(g, forKey: "out")
        CATransaction.commit()
        await sleep(seconds: 0.26)
        window.orderOut(nil)
        let s = session
        DispatchQueue.global().async { s.stopRunning() }
    }

    private func cycleSize() {
        let next = sizes.first { $0 > diameter + 1 } ?? sizes[0]
        let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
        diameter = next
        let side = diameter + pad * 2
        window.setFrame(CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side), display: true)
        window.contentView?.frame = CGRect(origin: .zero, size: CGSize(width: side, height: side))
        layout()
        container.add(Overlay.spring("transform.scale", from: 0.85, to: 1, damping: 10, stiffness: 260), forKey: "bounce")
    }
}

private final class BubbleView: NSView {
    var onDoubleClick: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2 { onDoubleClick?() } else { window?.performDrag(with: e) }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
}
