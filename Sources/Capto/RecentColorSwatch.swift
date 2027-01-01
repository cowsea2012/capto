import AppKit
import EditorCore
import MacPlatform

@MainActor final class RecentColorSwatch: NSButton {
    let color: Color
    var active = false {
        didSet {
            state = active ? .on : .off
            needsDisplay = true
        }
    }

    init(color: Color, target: AnyObject, action: Selector) {
        self.color = color
        super.init(frame: .zero)
        self.target = target
        self.action = action
        title = color.swatchLabel
        toolTip = color.swatchLabel
        setAccessibilityLabel("最近使用的顏色 \(color.swatchLabel)")
        setButtonType(.toggle)
        isBordered = false
        focusRingType = .exterior
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var acceptsFirstResponder: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 32, height: 26) }

    override func draw(_ dirtyRect: NSRect) {
        let rim = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 6, yRadius: 6)
        if active {
            EditorTheme.accent.setStroke()
            rim.lineWidth = 2
            rim.stroke()
        }
        let rect = bounds.insetBy(dx: 4, dy: 4)
        let chip = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
        NSGraphicsContext.saveGraphicsState()
        chip.addClip()
        if color.a < 1 {
            NSColor.white.setFill()
            rect.fill()
            NSColor.lightGray.setFill()
            let w = rect.width / 2, h = rect.height / 2
            NSRect(x: rect.minX, y: rect.minY, width: w, height: h).fill()
            NSRect(x: rect.midX, y: rect.midY, width: w, height: h).fill()
        }
        color.nsColor.setFill()
        chip.fill()
        if isHighlighted {
            NSColor.black.withAlphaComponent(0.2).setFill()
            chip.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.28).setStroke()
        chip.stroke()
    }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6).fill()
    }
    override var focusRingMaskBounds: NSRect { bounds }

    func animateSelection() {
        guard window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let feedback = CABasicAnimation(keyPath: "transform.scale")
        feedback.fromValue = 0.89
        feedback.toValue = 1
        feedback.duration = 0.15
        feedback.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer?.add(feedback, forKey: "selection")
    }
}
