import AppKit
import Testing
@testable import Capto

/// Native text-system regression tests, not a substitute for a real IME session.
@MainActor final class InlineCompositionTests {
    private var windows: [NSWindow] = []
    private func editor() -> InlineTextView {
        _ = NSApplication.shared
        let view = InlineTextView(frame: NSRect(x: 0, y: 0, width: 120, height: 100))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        window.makeFirstResponder(view)
        windows.append(window)
        view.isRichText = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.typingAttributes = [.font: NSFont.systemFont(ofSize: 38, weight: .bold)]
        return view
    }
    private func resize(_ view: InlineTextView, width: CGFloat? = nil) {
        view.setFrameSize(view.editingSize(fixedWidth: width, minimumHeight: 60, fontSize: 38))
    }
    private func lineCount(_ view: InlineTextView) -> Int {
        // A detached layout probe avoids switching the live NSTextView from TextKit 2
        // to TextKit 1, which itself discards marked text on current macOS.
        let storage = NSTextStorage(attributedString: view.attributedString())
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: view.frame.size)
        container.lineFragmentPadding = 0
        storage.addLayoutManager(manager); manager.addTextContainer(container)
        manager.ensureLayout(for: container)
        var count = 0
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { _, _, _, _, _ in count += 1 }
        return count
    }

    @Test func twoCodeCompositionUsesActualPreeditFontWithoutWrapping() {
        let view = editor()
        view.compositionDidChange = { [weak view] in if let view { self.resize(view) } }
        // Deliberately wider than the annotation font, as an IME's attributed preedit can be.
        let marked = NSAttributedString(string: "竹戈", attributes: [.font: NSFont.systemFont(ofSize: 84), .underlineStyle: NSUnderlineStyle.single.rawValue])
        view.setMarkedText(marked, selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.hasMarkedText())
        #expect(lineCount(view) == 1)
        #expect(view.string == "竹戈")
        view.insertText("我", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(!view.hasMarkedText())
        #expect(view.string == "我")
        #expect(lineCount(view) == 1)
    }

    @Test func fixedBoxOnlyExpandsDuringCompositionAndRestoresWrapping() {
        let view = editor()
        view.compositionDidChange = { [weak view] in if let view { self.resize(view, width: 45) } }
        view.setMarkedText("竹戈", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.frame.width > 45)
        #expect(lineCount(view) == 1)
        view.insertText("文字", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.frame.width == 45)
        #expect(lineCount(view) == 2)
    }

    @Test func compositionReplacementAndCancellationKeepSurroundingText() {
        let view = editor()
        view.string = "前後"
        view.setSelectedRange(NSRange(location: 1, length: 0))
        view.compositionDidChange = { [weak view] in if let view { self.resize(view) } }
        view.setMarkedText("竹", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        view.setMarkedText("竹戈", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.string == "前竹戈後")
        view.insertText("", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.string == "前後")
        #expect(!view.hasMarkedText())
    }

    @Test func explicitNewlinesAreRetainedDuringComposition() {
        let view = editor()
        view.string = "第一行\n"
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        view.compositionDidChange = { [weak view] in if let view { self.resize(view) } }
        view.setMarkedText("竹戈", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(lineCount(view) == 2)
        view.insertText("我", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.string == "第一行\n我")
        #expect(lineCount(view) == 2)
    }
}
