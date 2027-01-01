import AppKit

/// Shared chrome only; annotation colours and exported pixels remain document-owned.
enum EditorTheme {
    static let canvas = NSColor(srgbRed: 0.080, green: 0.089, blue: 0.105, alpha: 1)
    static let panel = NSColor(srgbRed: 0.125, green: 0.137, blue: 0.157, alpha: 1)
    static let control = NSColor(srgbRed: 0.180, green: 0.196, blue: 0.224, alpha: 1)
    static let hover = NSColor(srgbRed: 0.235, green: 0.259, blue: 0.294, alpha: 1)
    static let accent = NSColor(srgbRed: 0.45, green: 0.70, blue: 1, alpha: 1)
    static let selection = NSColor(srgbRed: 0.18, green: 0.28, blue: 0.40, alpha: 1)
    static let text = NSColor(srgbRed: 0.92, green: 0.94, blue: 0.97, alpha: 1)
    static let muted = NSColor(srgbRed: 0.62, green: 0.67, blue: 0.74, alpha: 1)
    static let border = NSColor.white.withAlphaComponent(0.08)
}

@MainActor class EditorButton: NSButton {
    enum Emphasis { case standard, primary, quiet, destructive }
    var emphasis: Emphasis = .standard { didSet { needsDisplay = true } }
    var iconOnly = false { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    private(set) var hovering = false
    private var hoverArea: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        font = .systemFont(ofSize: 12, weight: .medium)
        focusRingType = .exterior
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var intrinsicContentSize: NSSize {
        let width = iconOnly ? 34 : ceil((title as NSString).size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 12)]).width) + (image == nil ? 24 : 47)
        return NSSize(width: width, height: 34)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area); hoverArea = area
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override var isEnabled: Bool { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8)
        let engaged = isEnabled && (hovering || isHighlighted)
        let fill: NSColor = emphasis == .primary ? EditorTheme.accent : engaged ? EditorTheme.hover : emphasis == .quiet || emphasis == .destructive ? .clear : EditorTheme.control
        fill.withAlphaComponent(fill.alphaComponent * (isEnabled ? 1 : 0.35)).setFill(); path.fill()
        if isHighlighted && isEnabled { NSColor.black.withAlphaComponent(0.15).setFill(); path.fill() }
        let foreground: NSColor = !isEnabled ? EditorTheme.muted.withAlphaComponent(0.4) : emphasis == .primary ? EditorTheme.canvas : emphasis == .destructive && engaged ? .systemRed : EditorTheme.text
        let textSize = (title as NSString).size(withAttributes: [.font: font!])
        let contentWidth = iconOnly ? 16 : textSize.width + (image == nil ? 0 : 23)
        let start = (bounds.width - contentWidth) / 2
        if let image {
            let tinted = image.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .medium).applying(.init(paletteColors: [foreground]))) ?? image
            tinted.draw(in: NSRect(x: start, y: (bounds.height - 16) / 2, width: 16, height: 16), from: .zero, operation: .sourceOver, fraction: isEnabled ? 1 : 0.4, respectFlipped: true, hints: nil)
        }
        if !iconOnly {
            (title as NSString).draw(at: NSPoint(x: start + (image == nil ? 0 : 23), y: (bounds.height - textSize.height) / 2), withAttributes: [.font: font!, .foregroundColor: foreground])
        }
    }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8).fill() }
    override var focusRingMaskBounds: NSRect { bounds }
}

@MainActor final class EditorPanel: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layer?.backgroundColor = EditorTheme.panel.cgColor
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ dirtyRect: NSRect) {
        EditorTheme.border.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }
}
