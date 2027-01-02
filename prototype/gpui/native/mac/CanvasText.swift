import AppKit
import CoreGraphics
import PlatformContracts

// AppKit detaches the editor before Metal necessarily presents the canvas
// that closes its cutout. Keep only pixels behind GPUI, never a second editor.
@MainActor private final class TextUnderlay: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// GPUI owns the scroll view, its frame and focus. The AppKit text client owns
// all marked ranges and selection, including the candidate window anchor.
// Because GPUI's NativeView composites beneath the GPUI surface as an opaque
// cutout, we paint the exact cropped canvas pixels behind the transparent
// NSTextView so live typing appears seamlessly transparent over the image.
@MainActor final class CanvasText: NSScrollView, NSTextViewDelegate {
    let field = InlineTextView(frame: .zero)
    let token: String
    let sink: Sink
    private var pending = false
    private var backdropImage: CGImage?
    private var inkColor: NSColor = .systemPink
    private var fontSize: CGFloat = 24

    init(value: String, token: String, size: CGFloat, rgb: UInt32, sink: @escaping Sink) {
        self.token = token
        self.sink = sink
        self.fontSize = size
        self.inkColor = Self.makeColor(rgb)
        super.init(frame: NSRect(x: 0, y: 0, width: 320, height: 80))
        drawsBackground = false
        backgroundColor = .clear
        contentView.drawsBackground = false
        contentView.backgroundColor = .clear
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        field.frame = NSRect(origin: .zero, size: contentSize)
        field.minSize = NSSize(width: 0, height: 32)
        field.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        field.isVerticallyResizable = true
        field.isHorizontallyResizable = false
        field.autoresizingMask = [.width]
        field.textContainer?.containerSize = NSSize(width: contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        field.textContainer?.widthTracksTextView = true
        field.textContainer?.heightTracksTextView = false
        field.textContainerInset = NSSize(width: 5, height: 4)
        field.textContainer?.lineFragmentPadding = 0
        field.isRichText = false
        field.importsGraphics = false
        field.allowsUndo = true
        field.drawsBackground = false
        field.backgroundColor = .clear
        field.string = value
        field.setAccessibilityLabel(MacText.canvasText)
        field.setAccessibilityHelp(MacText.canvasHelp)
        field.preserveDraftOnResign = true
        field.finish = { [weak self] in self?.emit("textCommit"); return true }
        // Pressing Esc finishes text input instead of discarding typed text.
        field.cancel = { [weak self] in self?.emit("textCommit") }
        field.compositionDidChange = { [weak self] in self?.changed() }
        field.delegate = self
        documentView = field
        applyStyle(size: size, rgb: rgb)
        field.setSelectedRange(NSRange(location: (value as NSString).length, length: 0))
    }

    required init?(coder: NSCoder) { nil }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { window?.makeFirstResponder(field) ?? false }

    func prepareForDetach() {
        let area = bounds.intersection(visibleRect)
        guard let root = window?.contentView, !area.isEmpty,
              let bitmap = bitmapImageRepForCachingDisplay(in: area) else { return }
        cacheDisplay(in: area, to: bitmap)
        let image = NSImage(size: area.size)
        image.addRepresentation(bitmap)
        let cover = TextUnderlay(frame: convert(area, to: root))
        cover.imageScaling = .scaleAxesIndependently
        cover.image = image
        cover.setAccessibilityElement(false)
        root.addSubview(cover, positioned: .below, relativeTo: nil)
        // The next opaque canvas frame hides this immediately. The grace period
        // only bounds retention and never delays the commit or keyboard focus.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) { [weak cover] in
            cover?.removeFromSuperview()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if let cg = backdropImage, let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            ctx.interpolationQuality = .high
            // NSScrollView is flipped (origin top-left) when drawing, flip context so CGImage is upright.
            if isFlipped {
                ctx.translateBy(x: 0, y: bounds.height)
                ctx.scaleBy(x: 1, y: -1)
            }
            ctx.draw(cg, in: bounds)
            ctx.restoreGState()
        }
        super.draw(dirtyRect)
    }

    private static func makeColor(_ rgb: UInt32) -> NSColor {
        let r = CGFloat((rgb >> 16) & 255) / 255.0
        let g = CGFloat((rgb >> 8) & 255) / 255.0
        let b = CGFloat(rgb & 255) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    private func styleAttributes() -> [NSAttributedString.Key: Any] {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.white.withAlphaComponent(0.9)
        shadow.shadowOffset = NSSize(width: 0, height: 0)
        shadow.shadowBlurRadius = 1.5
        return [
            .font: NSFont.systemFont(ofSize: fontSize),
            .foregroundColor: inkColor,
            .shadow: shadow,
        ]
    }

    func applyStyle(size: CGFloat, rgb: UInt32) {
        fontSize = size
        inkColor = Self.makeColor(rgb)
        field.font = .systemFont(ofSize: fontSize)
        field.textColor = inkColor
        field.insertionPointColor = inkColor
        let attrs = styleAttributes()
        field.typingAttributes = attrs
        if !field.hasMarkedText(), let storage = field.textStorage, storage.length > 0 {
            let sel = field.selectedRange()
            storage.addAttributes(attrs, range: NSRange(location: 0, length: storage.length))
            field.setSelectedRange(sel)
        }
        field.needsDisplay = true
        needsDisplay = true
    }

    func setBackdrop(rgba: UnsafeRawPointer, width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        let byteCount = width * height * 4
        let data = Data(bytes: rgba, count: byteCount) as CFData
        guard let provider = CGDataProvider(data: data) else { return }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        backdropImage = CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
        needsDisplay = true
    }

    // GPUI forwards key equivalents to the embedded root. There is no AppKit
    // Edit menu in this window to dispatch these responder-chain actions.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard window?.firstResponder === field, flags == .command || flags == [.command, .shift] else {
            return super.performKeyEquivalent(with: event)
        }
        if flags == .command, event.keyCode == 36 || event.keyCode == 76 {
            if field.hasMarkedText() { field.unmarkText() } else { emit("textCommit") }
            return true
        }
        let key = event.charactersIgnoringModifiers?.lowercased()
        if key == "z", !field.hasMarkedText() {
            if flags.contains(.shift) { field.undoManager?.redo() } else { field.undoManager?.undo() }
            return true
        }
        guard flags == .command else { return super.performKeyEquivalent(with: event) }
        switch key {
        case "a": field.selectAll(nil)
        case "c": field.copy(nil)
        case "x": field.cut(nil)
        case "v": field.pasteAsPlainText(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    func textDidChange(_ notification: Notification) {
        if !field.hasMarkedText() {
            field.typingAttributes = styleAttributes()
        }
        changed()
    }

    private func changed() {
        guard !pending else { return }
        pending = true
        // A delegate notification can precede the final markedRange change.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pending = false
            self.emit("textChanged")
        }
    }

    private func emit(_ kind: String) {
        kind.withCString { key in token.withCString { data in sink(key, data, token.utf8.count) } }
    }
}

@_cdecl("lab_text_create")
public func createText(_ value: UnsafeRawPointer, _ length: Int, _ token: UnsafePointer<CChar>, _ size: Double, _ rgb: UInt32, _ sink: @escaping Sink) -> UnsafeMutableRawPointer {
    let host = MainActor.assumeIsolated {
        let string = String(decoding: UnsafeRawBufferPointer(start: value, count: length), as: UTF8.self)
        return CanvasText(value: string, token: String(cString: token), size: size, rgb: rgb, sink: sink)
    }
    return Unmanaged.passRetained(host).toOpaque()
}

@_cdecl("lab_text_set_style")
public func setTextStyle(_ view: UnsafeMutableRawPointer, _ size: Double, _ rgb: UInt32) {
    MainActor.assumeIsolated {
        Unmanaged<CanvasText>.fromOpaque(view).takeUnretainedValue().applyStyle(size: size, rgb: rgb)
    }
}

@_cdecl("lab_text_set_backdrop")
public func setTextBackdrop(_ view: UnsafeMutableRawPointer, _ rgba: UnsafeRawPointer, _ width: Int, _ height: Int) {
    MainActor.assumeIsolated {
        Unmanaged<CanvasText>.fromOpaque(view).takeUnretainedValue().setBackdrop(rgba: rgba, width: width, height: height)
    }
}

@_cdecl("lab_text_prepare_detach")
public func prepareTextDetach(_ view: UnsafeMutableRawPointer) {
    MainActor.assumeIsolated {
        Unmanaged<CanvasText>.fromOpaque(view).takeUnretainedValue().prepareForDetach()
    }
}

@_cdecl("lab_text_release")
public func releaseText(_ view: UnsafeMutableRawPointer) {
    MainActor.assumeIsolated { Unmanaged<CanvasText>.fromOpaque(view).release() }
}

public typealias TextReceiver = @convention(c) (UnsafeMutableRawPointer, UnsafeRawPointer?, Int) -> Void
@_cdecl("lab_text_read")
public func readText(_ view: UnsafeMutableRawPointer, _ finish: Bool, _ target: UnsafeMutableRawPointer, _ receive: TextReceiver) -> Bool {
    MainActor.assumeIsolated {
        let field = Unmanaged<CanvasText>.fromOpaque(view).takeUnretainedValue().field
        if finish && field.hasMarkedText() { field.unmarkText() }
        guard !field.hasMarkedText() else { return false }
        Data(field.string.utf8).withUnsafeBytes { receive(target, $0.baseAddress, $0.count) }
        return true
    }
}

@_cdecl("lab_text_height")
public func textHeight(_ view: UnsafeMutableRawPointer, _ width: Double) -> Double {
    MainActor.assumeIsolated {
        let field = Unmanaged<CanvasText>.fromOpaque(view).takeUnretainedValue().field
        let font = field.font?.pointSize ?? 16
        return field.editingSize(fixedWidth: max(10, width - 14), minimumHeight: font * 1.6, fontSize: font).height + 8
    }
}
