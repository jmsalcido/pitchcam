import AppKit
import QuartzCore

/// 3‑2‑1 HUD in the middle of the capture area. Shown before recording starts,
/// so it never ends up in the video.
@MainActor
enum Countdown {
    static func run(seconds: Int, centeredIn rect: CGRect, scale: CGFloat) async {
        guard seconds > 0 else { return }
        let size: CGFloat = 210
        let frame = CGRect(x: rect.midX - size / 2, y: rect.midY - size / 2, width: size, height: size)
        let w = Overlay.window(frame: frame, level: .screenSaver, clickThrough: true)
        let root = w.contentView!.layer!
        let bounds = CGRect(origin: .zero, size: frame.size)

        let bg = CALayer()
        bg.frame = bounds
        bg.cornerRadius = 52
        bg.backgroundColor = NSColor.black.withAlphaComponent(0.66).cgColor
        root.addSublayer(bg)

        let center = CGPoint(x: size / 2, y: size / 2)
        let arc = CGMutablePath()
        arc.addArc(center: center, radius: 78, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        let track = CAShapeLayer()
        track.path = arc
        track.fillColor = nil
        track.strokeColor = NSColor.white.withAlphaComponent(0.14).cgColor
        track.lineWidth = 7
        let progress = CAShapeLayer()
        progress.path = arc
        progress.fillColor = nil
        progress.strokeColor = NSColor(srgbRed: 1, green: 0.27, blue: 0.33, alpha: 1).cgColor
        progress.lineWidth = 7
        progress.lineCap = .round
        progress.strokeEnd = 0
        [track, progress].forEach { $0.contentsScale = scale; root.addSublayer($0) }

        let font = Overlay.rounded(96, .heavy)
        let number = Overlay.text("", font: font, scale: scale)
        let h = Overlay.size(of: "3", font: font).height
        number.frame = CGRect(x: 0, y: (size - h) / 2 - 4, width: size, height: h)
        root.addSublayer(number)

        w.alphaValue = 0
        w.orderFrontRegardless()
        root.add(Overlay.spring("transform.scale", from: 0.7, to: 1), forKey: "in")
        await Overlay.fade(w, to: 1, duration: 0.15)

        for n in stride(from: seconds, through: 1, by: -1) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            number.string = "\(n)"
            progress.strokeEnd = 0
            CATransaction.commit()

            number.add(Overlay.spring("transform.scale", from: 1.6, to: 1, damping: 13, stiffness: 260), forKey: "pop")
            let fadeIn = CABasicAnimation(keyPath: "opacity")
            fadeIn.fromValue = 0
            fadeIn.toValue = 1
            fadeIn.duration = 0.18
            number.add(fadeIn, forKey: "fade")

            let sweep = CABasicAnimation(keyPath: "strokeEnd")
            sweep.fromValue = 0
            sweep.toValue = 1
            sweep.duration = 1
            sweep.fillMode = .forwards
            sweep.isRemovedOnCompletion = false
            progress.add(sweep, forKey: "sweep")
            await sleep(seconds: 1)
        }

        let out = CABasicAnimation(keyPath: "transform.scale")
        out.toValue = 1.25
        out.duration = 0.18
        out.fillMode = .forwards
        out.isRemovedOnCompletion = false
        root.add(out, forKey: "out")
        await Overlay.fade(w, to: 0, duration: 0.16)
        w.orderOut(nil)
    }
}
