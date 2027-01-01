import AppKit
import Testing
@testable import Capto

@MainActor final class EditorChromeTests {
    @Test(arguments: [840, 1180]) func toolbarActionsDoNotOverlapAtSupportedWidths(_ width: Int) throws {
        _ = NSApplication.shared
        let controller = AppController()
        controller.buildWindow()
        let window = try #require(controller.window)
        defer { window.delegate = nil; window.close() }
        window.setContentSize(NSSize(width: width, height: width == 840 ? 578 : 758))
        let root = try #require(window.contentView)
        root.layoutSubtreeIfNeeded()
        #expect(abs(root.bounds.width-CGFloat(width)) < 0.5)
        controller.canvas.resizeCanvas()
        func buttons(in view: NSView) -> [EditorButton] {
            view.subviews.flatMap { child in (child as? EditorButton).map { [$0] } ?? buttons(in: child) }
        }
        let audio=try #require(controller.recordingAudioButton)
        let actions = buttons(in: root).filter { !$0.isHiddenOrHasHiddenAncestor && $0 !== audio }
        let audioRect=audio.convert(audio.bounds,to:root)
        #expect(audioRect.minX >= 0 && audioRect.maxX <= root.bounds.width)
        #expect(audioRect.width >= audio.intrinsicContentSize.width - 1)
        for (index, button) in actions.enumerated() {
            let rect = button.convert(button.bounds, to: root)
            #expect(!rect.intersects(audioRect))
            #expect(rect.minX >= 0 && rect.maxX <= root.bounds.width)
            #expect(rect.width >= button.intrinsicContentSize.width - 1)
            for other in actions.dropFirst(index + 1) {
                #expect(!rect.intersects(other.convert(other.bounds, to: root)))
            }
        }
        let capture=try #require(controller.captureButton)
        let modes=try #require(controller.capturePopup)
        let captureRect=capture.convert(capture.bounds,to:root), modeRect=modes.convert(modes.bounds,to:root)
        let modeInsets=modes.alignmentRectInsets
        #expect(modeInsets.top == 0 && modeInsets.bottom == 0 && modeInsets.left == 0 && modeInsets.right == 0)
        #expect(abs(captureRect.maxX-modeRect.minX) < 0.5)
        #expect(abs(captureRect.minY-modeRect.minY) < 0.5)
        #expect(abs(captureRect.maxY-modeRect.maxY) < 0.5)
        #expect(abs(modeRect.width-24) < 0.5)
        #expect(captureRect.height == modeRect.height)
        #expect(captureRect.height == audioRect.height)
        let originalAudioSize=audio.intrinsicContentSize
        controller.recordingSystemAudio=true
        #expect(audio.state == .on); #expect(audio.intrinsicContentSize == originalAudioSize)
        controller.recordingSystemAudio=false
        let documentActions = actions.filter { ["儲存專案", "複製", "匯出", "清除畫布", "尺寸", "拖出成品"].contains($0.title) }
        #expect(documentActions.count == 6)
        #expect(documentActions.allSatisfy { !$0.isEnabled })
        let blank=try #require(actions.first { $0.title == "新增空白" })
        #expect(blank.isEnabled && blank.action == #selector(AppController.newBlankCanvas))
        #expect(blank.iconOnly && blank.image != nil)
        controller.busy=true
        #expect(!blank.isEnabled)
        controller.busy=false
        controller.loadFixture()
        #expect(documentActions.allSatisfy { $0.isEnabled })
        #expect(blank.isEnabled)
        // Optional offscreen AppKit render. No App launch, permissions, captures,
        // user documents, login items or update checks are performed by this test.
        if let output = ProcessInfo.processInfo.environment["CAPTO_PREVIEW_DIRECTORY"] {
            root.layoutSubtreeIfNeeded()
            let bitmap = try #require(root.bitmapImageRepForCachingDisplay(in: root.bounds))
            root.cacheDisplay(in: root.bounds, to: bitmap)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: output).appendingPathComponent("editor-\(width).png"))
            func captureControls(in view: NSView) -> CaptureControlsView? {
                if let controls=view as? CaptureControlsView { return controls }
                for child in view.subviews { if let controls=captureControls(in:child) { return controls } }
                return nil
            }
            let controls=try #require(captureControls(in:root))
            let preview=try #require(controls.bitmapImageRepForCachingDisplay(in:controls.bounds))
            controls.cacheDisplay(in:controls.bounds,to:preview)
            try #require(preview.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:output).appendingPathComponent("capture-controls-\(width).png"))

        }
    }
}
