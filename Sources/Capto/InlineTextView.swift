import AppKit

/// A real NSTextView keeps the native input method, selection, paste and undo behavior.
@MainActor final class InlineTextView: NSTextView {
    var finish: (() -> Bool)?
    var cancel: (() -> Void)?
    var compositionDidChange: (() -> Void)?
    var preserveDraftOnResign=false
    private let textUndo=UndoManager()
    override var undoManager: UndoManager? { textUndo }

    // NSTextView may notify its delegate before its marked range has settled.
    // Lay out again after the input client operation, including cancellation.
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        compositionDidChange?()
    }
    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        compositionDidChange?()
    }
    override func unmarkText() {
        super.unmarkText()
        compositionDidChange?()
    }

    /// Measure the actual attributed preedit, including fonts supplied by the IME.
    /// A fixed box may temporarily grow during composition; its document bounds
    /// stay untouched and normal wrapping returns immediately after confirmation.
    func editingSize(fixedWidth: CGFloat?, minimumHeight: CGFloat, fontSize: CGFloat) -> NSSize {
        let value = NSMutableAttributedString(attributedString: attributedString())
        if value.length == 0 || string.hasSuffix("\n") {
            value.append(NSAttributedString(string: " ", attributes: typingAttributes))
        }
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let natural = value.boundingRect(with: NSSize(width: 1_000_000, height: 1_000_000), options: options)
        let naturalWidth = max(120, ceil(natural.width) + 12)
        let width = fixedWidth.map { hasMarkedText() ? max($0, naturalWidth) : $0 } ?? naturalWidth
        let measured = value.boundingRect(with: NSSize(width: max(0.01, width), height: 1_000_000), options: options)
        return NSSize(width: width, height: max(minimumHeight, ceil(measured.height) + fontSize * 1.5))
    }
    override func resignFirstResponder() -> Bool {
        if !preserveDraftOnResign { guard finish?() ?? true else { return false } }
        return super.resignFirstResponder()
    }
    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), event.keyCode == 53 { cancel?(); return }
        if !hasMarkedText(), event.keyCode == 36, event.modifierFlags.contains(.command) { _=finish?(); return }
        super.keyDown(with:event)
    }
}
