import AppKit
import QuartzCore

/// Full-screen dimmed overlay on every display; drag to select an area.
@MainActor
final class RegionSelector {
    private var windows: [NSWindow] = []
    private var views: [SelectionView] = []
    private var continuation: CheckedContinuation<(CGRect, NSScreen)?, Never>?

    func select() async -> (CGRect, NSScreen)? {
        await withCheckedContinuation { c in
            continuation = c
            show()
        }
    }

    private func show() {
        let mouse = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            let w = Overlay.window(frame: screen.frame, level: .screenSaver, clickThrough: false)
            let v = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size), scale: screen.backingScaleFactor)
            v.onBegin = { [weak self, weak v] in
                self?.views.filter { $0 !== v }.forEach { $0.selection = nil }
            }
            v.onConfirm = { [weak self] local in
                let r = (local ?? CGRect(origin: .zero, size: screen.frame.size))
                    .offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
                self?.finish((r.integral, screen))
            }
            v.onCancel = { [weak self] in self?.finish(nil) }
            w.contentView = v
            w.acceptsMouseMovedEvents = true
            w.alphaValue = 0
            windows.append(w)
            views.append(v)
            if screen.frame.contains(mouse) { w.makeKeyAndOrderFront(nil) } else { w.orderFrontRegardless() }
            w.makeFirstResponder(v)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                w.animator().alphaValue = 1
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        NSCursor.crosshair.set()
    }

    private func finish(_ result: (CGRect, NSScreen)?) {
        guard let c = continuation else { return }
        continuation = nil
        let ws = windows
        Task { @MainActor in
            await withTaskGroup(of: Void.self) { g in
                for w in ws { g.addTask { await Overlay.fade(w, to: 0, duration: 0.18) } }
            }
            ws.forEach { $0.orderOut(nil) }
            NSCursor.arrow.set()
            c.resume(returning: result)
        }
        windows = []
        views = []
    }
}

final class SelectionView: NSView {
    var selection: CGRect? { didSet { redraw() } }
    var onConfirm: ((CGRect?) -> Void)?
    var onCancel: (() -> Void)?
    var onBegin: (() -> Void)?

    private var dragStart: CGPoint?
    private var moveOffset: CGPoint?
    private let scale: CGFloat

    private let dim = CAShapeLayer()
    private let border = CAShapeLayer()
    private let glow = CAShapeLayer()
    private let sizeBG = CALayer()
    private let sizeText: CATextLayer
    private let hintBG = CALayer()
    private let hintText: CATextLayer
    private let sizeFont = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
    private let hintFont = NSFont.systemFont(ofSize: 15, weight: .medium)

    init(frame: CGRect, scale: CGFloat) {
        self.scale = scale
        sizeText = Overlay.text("", font: sizeFont, scale: scale)
        hintText = Overlay.text("", font: hintFont, scale: scale)
        super.init(frame: frame)
        wantsLayer = true
        let root = layer!

        dim.fillRule = .evenOdd
        dim.fillColor = NSColor.black.withAlphaComponent(0.45).cgColor
        root.addSublayer(dim)

        glow.fillColor = nil
        glow.strokeColor = NSColor.systemBlue.withAlphaComponent(0.35).cgColor
        glow.lineWidth = 8
        root.addSublayer(glow)

        border.fillColor = nil
        border.strokeColor = NSColor.white.cgColor
        border.lineWidth = 2
        border.lineDashPattern = [8, 6]
        let ants = CABasicAnimation(keyPath: "lineDashPhase")
        ants.fromValue = 0
        ants.toValue = -14
        ants.duration = 0.6
        ants.repeatCount = .infinity
        border.add(ants, forKey: "ants")
        root.addSublayer(border)

        for (bg, t) in [(sizeBG, sizeText), (hintBG, hintText)] {
            bg.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
            bg.cornerRadius = 8
            bg.addSublayer(t)
            root.addSublayer(bg)
        }
        hintBG.cornerRadius = 14
        redraw()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseDown(with e: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        onBegin?()
        let p = convert(e.locationInWindow, from: nil)
        if let s = selection, s.contains(p) {
            if e.clickCount >= 2 { onConfirm?(s); return }
            moveOffset = CGPoint(x: p.x - s.minX, y: p.y - s.minY)
        } else {
            dragStart = p
            selection = nil
        }
    }

    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if let o = moveOffset, var s = selection {
            s.origin = CGPoint(x: min(max(0, p.x - o.x), bounds.width - s.width),
                               y: min(max(0, p.y - o.y), bounds.height - s.height))
            selection = s
        } else if let a = dragStart {
            selection = CGRect(x: min(a.x, p.x), y: min(a.y, p.y),
                               width: abs(p.x - a.x), height: abs(p.y - a.y)).intersection(bounds)
        }
    }

    override func mouseUp(with e: NSEvent) {
        dragStart = nil
        moveOffset = nil
        if let s = selection, s.width < 40 || s.height < 40 { selection = nil }
    }

    override func rightMouseDown(with e: NSEvent) { onCancel?() }

    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 36, 76: onConfirm?(selection)  // Return / Enter
        case 53: onCancel?()  // Esc
        default: super.keyDown(with: e)
        }
    }

    private func redraw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let path = CGMutablePath()
        path.addRect(bounds)
        if let s = selection { path.addRect(s) }
        dim.path = path
        border.path = selection.map { CGPath(rect: $0, transform: nil) }
        glow.path = border.path

        let hint = selection == nil
            ? "Drag to select an area   ·   Enter = whole screen   ·   Esc = cancel"
            : "Enter or double-click to record   ·   drag inside to move   ·   Esc = cancel"
        place(hintText, in: hintBG, text: hint, font: hintFont, padX: 18, padY: 10,
              at: CGPoint(x: bounds.midX, y: bounds.maxY - 110), anchorCenter: true)

        if let s = selection {
            sizeBG.isHidden = false
            let label = "\(Int(s.width)) × \(Int(s.height))"
            let sz = Overlay.size(of: label, font: sizeFont)
            var origin = CGPoint(x: s.maxX - sz.width - 20, y: s.minY - sz.height - 18)
            if origin.y < 8 { origin.y = s.minY + 8 }
            place(sizeText, in: sizeBG, text: label, font: sizeFont, padX: 10, padY: 5, at: origin, anchorCenter: false)
        } else {
            sizeBG.isHidden = true
        }
    }

    private func place(_ t: CATextLayer, in bg: CALayer, text: String, font: NSFont,
                       padX: CGFloat, padY: CGFloat, at p: CGPoint, anchorCenter: Bool) {
        t.string = text
        let sz = Overlay.size(of: text, font: font)
        let w = ceil(sz.width) + padX * 2, h = ceil(sz.height) + padY * 2
        bg.frame = anchorCenter
            ? CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h)
            : CGRect(x: p.x, y: p.y, width: w, height: h)
        t.frame = CGRect(x: padX, y: padY - 1, width: ceil(sz.width), height: ceil(sz.height) + 2)
    }
}
