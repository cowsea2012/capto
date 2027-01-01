import AppKit
import PlatformContracts

// GPUI owns the scroll view, its frame and focus. The AppKit text client owns
// all marked ranges and selection, including the candidate window anchor.
@MainActor final class CanvasText: NSScrollView, NSTextViewDelegate {
    let field = InlineTextView(frame: .zero)
    let token: String
    let sink: Sink
    private var pending = false

    init(value: String, token: String, size: CGFloat, sink: @escaping Sink) {
        self.token = token
        self.sink = sink
        super.init(frame: NSRect(x:0, y:0, width:320, height:80))
        drawsBackground = true
        backgroundColor = .white
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        field.frame = NSRect(origin:.zero, size:contentSize)
        field.minSize = NSSize(width:0, height:32)
        field.maxSize = NSSize(width:CGFloat.greatestFiniteMagnitude, height:CGFloat.greatestFiniteMagnitude)
        field.isVerticallyResizable = true
        field.isHorizontallyResizable = false
        field.autoresizingMask = [.width]
        field.textContainer?.containerSize = NSSize(width:contentSize.width, height:CGFloat.greatestFiniteMagnitude)
        field.textContainer?.widthTracksTextView = true
        field.textContainer?.heightTracksTextView = false
        field.textContainerInset = NSSize(width:5,height:4)
        field.textContainer?.lineFragmentPadding = 0
        field.isRichText = false
        field.importsGraphics = false
        field.allowsUndo = true
        field.backgroundColor = .white
        field.textColor = .black
        field.insertionPointColor = .systemBlue
        field.string = value
        field.font = .systemFont(ofSize:size)
        field.setAccessibilityLabel(MacText.canvasText)
        field.setAccessibilityHelp(MacText.canvasHelp)
        field.preserveDraftOnResign = true
        field.finish = { [weak self] in self?.emit("textCommit"); return true }
        field.cancel = { [weak self] in self?.emit("textCancel") }
        field.compositionDidChange = { [weak self] in self?.changed() }
        field.delegate = self
        documentView = field
        field.setSelectedRange(NSRange(location:(value as NSString).length,length:0))
    }
    required init?(coder:NSCoder) { nil }
    override var acceptsFirstResponder:Bool { true }
    override func becomeFirstResponder() -> Bool { window?.makeFirstResponder(field) ?? false }

    // GPUI forwards key equivalents to the embedded root. There is no AppKit
    // Edit menu in this window to dispatch these responder-chain actions.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard window?.firstResponder === field, flags == .command || flags == [.command, .shift] else {
            return super.performKeyEquivalent(with:event)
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
        guard flags == .command else { return super.performKeyEquivalent(with:event) }
        switch key {
        case "a": field.selectAll(nil)
        case "c": field.copy(nil)
        case "x": field.cut(nil)
        case "v": field.pasteAsPlainText(nil)
        default: return super.performKeyEquivalent(with:event)
        }
        return true
    }

    func textDidChange(_ notification: Notification) { changed() }
    private func changed() {
        guard !pending else { return }
        pending = true
        // A delegate notification can precede the final markedRange change.
        DispatchQueue.main.async { [weak self] in
            guard let self else {return}
            self.pending = false
            self.emit("textChanged")
        }
    }
    private func emit(_ kind:String) {
        kind.withCString { key in token.withCString { data in sink(key,data,token.utf8.count) } }
    }
}

@_cdecl("lab_text_create")
public func createText(_ value:UnsafeRawPointer, _ length:Int, _ token:UnsafePointer<CChar>, _ size:Double, _ sink:@escaping Sink) -> UnsafeMutableRawPointer {
    let host = MainActor.assumeIsolated {
        let string = String(decoding:UnsafeRawBufferPointer(start:value,count:length),as:UTF8.self)
        return CanvasText(value:string, token:String(cString:token), size:size, sink:sink)
    }
    return Unmanaged.passRetained(host).toOpaque()
}

@_cdecl("lab_text_release")
public func releaseText(_ view: UnsafeMutableRawPointer) {
    MainActor.assumeIsolated { Unmanaged<CanvasText>.fromOpaque(view).release() }
}

public typealias TextReceiver = @convention(c) (UnsafeMutableRawPointer,UnsafeRawPointer?,Int) -> Void
@_cdecl("lab_text_read")
public func readText(_ view:UnsafeMutableRawPointer, _ finish:Bool, _ target:UnsafeMutableRawPointer, _ receive:TextReceiver) -> Bool {
    MainActor.assumeIsolated {
        let field = Unmanaged<CanvasText>.fromOpaque(view).takeUnretainedValue().field
        if finish && field.hasMarkedText() { field.unmarkText() }
        guard !field.hasMarkedText() else { return false }
        Data(field.string.utf8).withUnsafeBytes { receive(target,$0.baseAddress,$0.count) }
        return true
    }
}

@_cdecl("lab_text_height")
public func textHeight(_ view:UnsafeMutableRawPointer, _ width:Double) -> Double {
    MainActor.assumeIsolated {
        let field = Unmanaged<CanvasText>.fromOpaque(view).takeUnretainedValue().field
        let font = field.font?.pointSize ?? 16
        return field.editingSize(fixedWidth:max(10,width-14), minimumHeight:font*1.6, fontSize:font).height + 8
    }
}
