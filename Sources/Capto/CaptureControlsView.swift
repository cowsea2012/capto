import AppKit

/// The centre toolbar has two distinct tasks. Keep its sizing stable across modes and recording states.
@MainActor final class CaptureControlsView: NSStackView {
    let capture = CaptureActionButton(frame: .zero)
    let modes = CaptureMenuButton(frame: .zero, pullsDown: true)
    let record = RecordingActionButton(frame: .zero)
    let audio = SystemAudioButton(frame: .zero)

    init(target: AnyObject, captureAction: Selector, modeAction: Selector, recordAction: Selector, audioAction: Selector) {
        super.init(frame: .zero)
        capture.target = target; capture.action = captureAction
        capture.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: nil)
        modes.addItems(withTitles: ["", "十字框選速拍", "全螢幕速拍", "視窗速拍…"])
        modes.target = target; modes.action = modeAction
        modes.setAccessibilityLabel("選擇速拍模式"); modes.toolTip = "選擇速拍模式"
        record.title = "區域錄影"; record.target = target; record.action = recordAction
        record.setAccessibilityLabel("區域錄影"); record.toolTip = "十字框選完成後直接錄影"
        audio.title = "聲音"; audio.target = target; audio.action = audioAction
        audio.setButtonType(.toggle)
        audio.setAccessibilityLabel("錄製系統聲音")
        audio.toolTip = "關閉為靜音；開啟只錄系統聲音，不錄麥克風。錄影期間無法更改。"
        let split = NSStackView(views: [capture, modes]); split.spacing = 0; split.alignment = .centerY
        let recording = NSStackView(views: [record, audio]); recording.spacing = 6; recording.alignment = .centerY
        let divider = NSBox(); divider.boxType = .separator
        divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
        divider.heightAnchor.constraint(equalToConstant: 18).isActive = true
        orientation = .horizontal; alignment = .centerY; spacing = 8
        for view in [split, divider, recording] { addArrangedSubview(view) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

@MainActor private enum CaptureChrome {
    static let height: CGFloat = 32
    static let blueSurface = NSColor(srgbRed: 0.18, green: 0.255, blue: 0.35, alpha: 1)
    static func symbol(_ name: String, color: NSColor, rect: NSRect, enabled: Bool) {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium).applying(.init(paletteColors: [color])))
        image?.draw(in: rect, from: .zero, operation: .sourceOver, fraction: enabled ? 1 : 0.35, respectFlipped: true, hints: nil)
    }
    static func text(_ text: String, font: NSFont, color: NSColor, x: CGFloat, bounds: NSRect) {
        let size = (text as NSString).size(withAttributes: [.font: font])
        (text as NSString).draw(at: NSPoint(x: x, y: (bounds.height - size.height) / 2), withAttributes: [.font: font, .foregroundColor: color])
    }
    static func surface(_ rect: NSRect, fill: NSColor, stroke: NSColor) {
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        fill.setFill(); path.fill(); stroke.setStroke(); path.lineWidth = 1; path.stroke()
    }
}

@MainActor final class CaptureActionButton: EditorButton {
    override var intrinsicContentSize: NSSize { NSSize(width: 92, height: CaptureChrome.height) }
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds).addClip()
        let enabled = isEnabled, engaged = enabled && (hovering || isHighlighted)
        let fill = engaged ? EditorTheme.selection : CaptureChrome.blueSurface
        CaptureChrome.surface(NSRect(x: 0, y: 0, width: bounds.width + 8, height: bounds.height), fill: fill.withAlphaComponent(enabled ? 1 : 0.3), stroke: EditorTheme.accent.withAlphaComponent(enabled ? 0.25 : 0.08))
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        let textWidth = (title as NSString).size(withAttributes: [.font: font]).width
        let start = (bounds.width - textWidth - 21) / 2
        CaptureChrome.symbol("viewfinder", color: EditorTheme.accent, rect: NSRect(x: start, y: (bounds.height - 14) / 2, width: 14, height: 14), enabled: enabled)
        CaptureChrome.text(title, font: font, color: EditorTheme.text.withAlphaComponent(enabled ? 1 : 0.35), x: start + 21, bounds: bounds)
    }
}

/// Retain NSPopUpButton's native menu, arrow keys and menu validation; only draw its joined segment.
@MainActor final class CaptureMenuButton: NSPopUpButton {
    private var hovering = false
    private var hoverArea: NSTrackingArea?
    // Native popup cells add bezel padding once displayed. Our custom segment
    // draws to its full bounds, so its layout and drawing rectangles must match.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override var intrinsicContentSize: NSSize { NSSize(width: 24, height: CaptureChrome.height) }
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
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds).addClip()
        let enabled = isEnabled, engaged = enabled && (hovering || isHighlighted)
        CaptureChrome.surface(NSRect(x: -8, y: 0, width: bounds.width + 8, height: bounds.height), fill: (engaged ? EditorTheme.selection : CaptureChrome.blueSurface).withAlphaComponent(enabled ? 1 : 0.3), stroke: EditorTheme.accent.withAlphaComponent(enabled ? 0.25 : 0.08))
        EditorTheme.accent.withAlphaComponent(enabled ? 0.22 : 0.08).setFill()
        NSRect(x: 0, y: 9, width: 1, height: bounds.height - 18).fill()
        CaptureChrome.symbol("chevron.down", color: EditorTheme.accent, rect: NSRect(x: (bounds.width - 10) / 2, y: (bounds.height - 10) / 2, width: 10, height: 10), enabled: enabled)
    }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7).fill() }
    override var focusRingMaskBounds: NSRect { bounds }
}

@MainActor final class RecordingActionButton: EditorButton {
    var isRecording = false { didSet { needsDisplay = true } }
    override var intrinsicContentSize: NSSize { NSSize(width: 94, height: CaptureChrome.height) }
    override func draw(_ dirtyRect: NSRect) {
        let enabled = isEnabled, engaged = enabled && (hovering || isHighlighted)
        let fill = isRecording ? NSColor.systemRed.withAlphaComponent(engaged ? 0.2 : 0.12) : (engaged ? EditorTheme.hover : EditorTheme.control.withAlphaComponent(0.55))
        CaptureChrome.surface(bounds, fill: fill.withAlphaComponent(enabled ? fill.alphaComponent : 0.2), stroke: isRecording ? NSColor.systemRed.withAlphaComponent(0.35) : EditorTheme.border)
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        let width = (title as NSString).size(withAttributes: [.font: font]).width
        let start = (bounds.width - width - 21) / 2
        let icon = NSRect(x: start + 2, y: (bounds.height - 12) / 2, width: 12, height: 12)
        let color = isRecording ? NSColor.systemRed : EditorTheme.muted
        color.withAlphaComponent(enabled ? 1 : 0.35).setFill()
        if isRecording { NSBezierPath(roundedRect: icon.insetBy(dx: 2, dy: 2), xRadius: 1.5, yRadius: 1.5).fill() }
        else {
            let ring = NSBezierPath(ovalIn: icon.insetBy(dx: 0.75, dy: 0.75)); ring.lineWidth = 1.5
            color.withAlphaComponent(enabled ? 1 : 0.35).setStroke(); ring.stroke()
            NSBezierPath(ovalIn: icon.insetBy(dx: 3.5, dy: 3.5)).fill()
        }
        CaptureChrome.text(title, font: font, color: EditorTheme.text.withAlphaComponent(enabled ? 0.9 : 0.35), x: start + 21, bounds: bounds)
    }
}

/// An NSButton toggle keeps standard keyboard/accessibility behaviour while drawing a compact audio switch.
@MainActor final class SystemAudioButton: EditorButton {
    override var state: NSControl.StateValue { didSet { needsDisplay = true } }
    override var intrinsicContentSize: NSSize { NSSize(width: 82, height: CaptureChrome.height) }
    override func draw(_ dirtyRect: NSRect) {
        let enabled = isEnabled, on = state == .on
        let opacity: CGFloat = enabled ? 1 : 0.35
        if enabled && (hovering || isHighlighted) {
            CaptureChrome.surface(bounds, fill: EditorTheme.control.withAlphaComponent(0.6), stroke: .clear)
        }
        let color = on ? EditorTheme.accent : EditorTheme.muted
        CaptureChrome.symbol(on ? "speaker.wave.2" : "speaker.slash", color: color, rect: NSRect(x: 5, y: (bounds.height - 12) / 2, width: 12, height: 12), enabled: enabled)
        CaptureChrome.text("聲音", font: .systemFont(ofSize: 11, weight: .medium), color: color.withAlphaComponent(opacity), x: 23, bounds: bounds)
        let track = NSRect(x: 54, y: (bounds.height - 12) / 2, width: 22, height: 12)
        (on ? EditorTheme.accent : EditorTheme.hover).withAlphaComponent(opacity).setFill()
        NSBezierPath(roundedRect: track, xRadius: 6, yRadius: 6).fill()
        (on ? NSColor.white : EditorTheme.muted).withAlphaComponent(opacity).setFill()
        NSBezierPath(ovalIn: NSRect(x: track.minX + (on ? 12 : 2), y: track.minY + 2, width: 8, height: 8)).fill()
    }
}
