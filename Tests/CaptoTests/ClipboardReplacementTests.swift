import AppKit
import Foundation
import Testing
import EditorCore
import DocumentStore
import MacPlatform
import PlatformContracts
@testable import Capto

@MainActor final class ClipboardReplacementTests {
    func withController(_ body: (AppController, NSPasteboard, URL) throws -> Void) throws {
        _ = NSApplication.shared
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("CaptoClipboardTests-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let pasteboard=NSPasteboard.withUniqueName()
        let controller=AppController()
        controller.clipboard=MacClipboard(pasteboard:pasteboard)
        controller.annotationClipboard=MacAnnotationClipboard(pasteboard:pasteboard)
        controller.recovery=RecoveryStore(root:root.appendingPathComponent("Recovery"))
        controller.buildWindow()
        controller.replacementConfirmation={ _ in Issue.record("Unexpected replacement prompt"); return .alertFirstButtonReturn }
        defer {
            controller.recoveryTimer?.invalidate()
            controller.window.delegate=nil; controller.window.close()
            pasteboard.releaseGlobally()
            try? FileManager.default.removeItem(at:root)
        }
        try body(controller,pasteboard,root)
    }
    func loadArrow(_ controller: AppController) throws -> Annotation {
        let context=try #require(ImageCodec.context(200,160))
        context.setFillColor(NSColor.blue.cgColor); context.fill(CGRect(x:0,y:0,width:200,height:160))
        let image=ImageAsset(data:try ImageCodec.encode(#require(context.makeImage())),width:200,height:160)
        try controller.session.open(image,name:"原圖片")
        let arrow=Annotation(tool:.arrow,points:[.init(30,40),.init(130,100)])
        try controller.session.edit("新增箭頭") { $0.objects.append(arrow) }
        controller.canvas.selected=arrow.id
        return arrow
    }
    @Test func canvasCopyPastePreservesEditableArrowAndOriginalImageWithUndo() throws {
        try withController { controller,pasteboard,_ in
            let arrow=try loadArrow(controller)
            let source=controller.session.source, id=controller.session.document?.id
            controller.canvas.copy(nil)
            #expect(try controller.annotationClipboard.read() == arrow)
            #expect(pasteboard.data(forType:.png) == nil)
            #expect(controller.session.history?.undoName == "新增箭頭")
            controller.canvas.paste(nil)
            let objects=try #require(controller.session.document?.objects)
            #expect(objects.count == 2)
            #expect(objects[0] == arrow)
            #expect(objects[1].id != arrow.id)
            #expect(objects[1].style == arrow.style && objects[1].tool == .arrow)
            #expect(objects[1].points == arrow.points.map { $0 + Point(20,20) })
            #expect(controller.canvas.selected == objects[1].id)
            #expect(controller.session.document?.id == id && controller.session.source == source)
            controller.session.undo(); #expect(controller.session.document?.objects == [arrow])
            controller.session.redo(); #expect(controller.session.document?.objects == objects)
        }
    }
    @Test func explicitImageCopyAndUnselectedCopyUseImageAndPasteRequiresConfirmation() throws {
        try withController { controller,pasteboard,_ in
            _=try loadArrow(controller)
            let original=try #require(controller.session.document), source=controller.session.source
            controller.canvas.copy(nil)
            controller.copyImage()
            #expect(try controller.annotationClipboard.read() == nil)
            #expect(try ImageCodec.decode(#require(pasteboard.data(forType:.png))).width == 200)
            var prompts=0
            controller.replacementConfirmation={ alert in
                prompts += 1
                #expect(alert.messageText.contains("貼上圖片"))
                #expect(alert.buttons[0].title == "取消" && alert.buttons[0].keyEquivalent == "\r")
                #expect(alert.informativeText.contains("⌘Z 無法還原"))
                return .alertFirstButtonReturn
            }
            controller.canvas.paste(nil)
            #expect(prompts == 1)
            #expect(controller.session.document == original && controller.session.source == source)
            #expect(controller.session.history?.undoName == "新增箭頭")
            #expect(try controller.recovery.entries().isEmpty)
            controller.canvas.selected=nil; controller.canvas.copy(nil)
            #expect(pasteboard.data(forType:.png) != nil)
            #expect(try controller.annotationClipboard.read() == nil)
        }
    }
    @Test func repeatedPastesAdvanceAndNewCopyOrDocumentRestartsOffset() throws {
        try withController { controller,_,_ in
            let arrow=try loadArrow(controller)
            controller.canvas.copy(nil)
            for count in 1...3 {
                controller.canvas.paste(nil)
                let pasted=try #require(controller.session.document?.objects.last)
                #expect(pasted.points == arrow.points.map { $0 + Point(Double(count)*20,Double(count)*20) })
            }
            let objects=try #require(controller.session.document?.objects)
            #expect(Set(objects.map(\.id)).count == 4)
            controller.session.undo()
            #expect(controller.session.document?.objects.count == 3)
            controller.session.redo()
            #expect(controller.session.document?.objects == objects)
            controller.canvas.selected=arrow.id; controller.canvas.copy(nil)
            controller.canvas.paste(nil)
            #expect(controller.session.document?.objects.last?.points == arrow.points.map { $0 + Point(20,20) })
            let source=controller.session.source
            try controller.session.open(ImageAsset(data:source,width:200,height:160),name:"另一張圖片")
            controller.canvas.paste(nil)
            #expect(controller.session.document?.objects.count == 1)
            #expect(controller.session.document?.objects.last?.points == arrow.points.map { $0 + Point(20,20) })
        }
    }
    private func mouse(_ type: NSEvent.EventType, at point: Point, in controller: AppController, clickCount: Int = 1) throws -> NSEvent {
        let location=controller.canvas.convert(controller.canvas.viewPoint(point),to:nil)
        return try #require(NSEvent.mouseEvent(with:type,location:location,modifierFlags:[],timestamp:0,windowNumber:controller.window.windowNumber,context:nil,eventNumber:0,clickCount:clickCount,pressure:1))
    }
    private func loadText(_ controller: AppController) throws -> Annotation {
        _=try loadArrow(controller)
        var text=Annotation(tool:.text,points:[.init(30,30),.init(170,130)])
        text.text="可複製的文字框"; text=TextLayout.fitted(text)
        try controller.session.edit("新增文字") { $0.objects.append(text) }
        controller.window.contentView?.layoutSubtreeIfNeeded(); controller.canvas.refresh()
        controller.canvas.selected=nil
        return text
    }
    @Test(arguments:[1,2]) func firstClickSelectsCopyableTextThenAnotherSingleClickEdits(_ clickCount: Int) throws {
        try withController { controller,_,_ in
            let text=try loadText(controller)
            let point=Point(100,80)
            controller.canvas.mouseDown(with:try mouse(.leftMouseDown,at:point,in:controller,clickCount:clickCount))
            controller.canvas.mouseUp(with:try mouse(.leftMouseUp,at:point,in:controller,clickCount:clickCount))
            #expect(controller.canvas.selected == text.id)
            #expect(controller.window.firstResponder === controller.canvas)
            #expect(controller.session.history?.undoName == "新增文字")
            controller.canvas.copy(nil)
            #expect(try controller.annotationClipboard.read() == text)
            controller.canvas.mouseDown(with:try mouse(.leftMouseDown,at:point,in:controller))
            controller.canvas.mouseUp(with:try mouse(.leftMouseUp,at:point,in:controller))
            let editor=try #require(controller.window.firstResponder as? InlineTextView)
            #expect(editor.string == text.text)
            editor.string="第二次點擊後編輯"
            #expect(controller.canvas.finishTextEditing())
            #expect(controller.session.document?.objects.last?.text == "第二次點擊後編輯")
            controller.session.undo()
            #expect(controller.session.document?.objects.last == text)
        }
    }
    @Test func selectedTextDragAndCornerClickDoNotEnterTextEditing() throws {
        try withController { controller,_,_ in
            let text=try loadText(controller)
            controller.canvas.selected=text.id
            let point=Point(100,80), destination=Point(110,90)
            controller.canvas.mouseDown(with:try mouse(.leftMouseDown,at:point,in:controller))
            controller.canvas.mouseDragged(with:try mouse(.leftMouseDragged,at:destination,in:controller))
            controller.canvas.mouseUp(with:try mouse(.leftMouseUp,at:destination,in:controller))
            #expect(controller.window.firstResponder === controller.canvas)
            let moved=try #require(controller.session.document?.objects.last)
            #expect(moved.points == text.points.map { $0 + Point(10,10) })
            let corner=moved.points[0]
            controller.canvas.mouseDown(with:try mouse(.leftMouseDown,at:corner,in:controller))
            controller.canvas.mouseUp(with:try mouse(.leftMouseUp,at:corner,in:controller))
            #expect(controller.window.firstResponder === controller.canvas)
            #expect(controller.session.document?.objects.last == moved)
        }
    }
    @Test func approvedImagePasteRetainsRecoverableSavedProject() throws {
        try withController { controller,_,root in
            _=try loadArrow(controller)
            controller.session.markSaved()
            let original=try #require(controller.session.stored())
            controller.projectURL=root.appendingPathComponent("saved.capto")
            controller.copyImage()
            var prompts=0
            controller.replacementConfirmation={ _ in prompts += 1; return .alertSecondButtonReturn }
            controller.pasteImage()
            #expect(prompts == 1)
            #expect(controller.session.document?.id != original.document.id)
            #expect(controller.session.document?.objects.isEmpty == true)
            #expect(controller.projectURL == nil)
            let url=try #require(controller.recovery.entries().first { $0.lastPathComponent == original.document.id.uuidString+".capto" })
            let recovered=try ProjectStore().load(url)
            #expect(recovered.document == original.document && recovered.source == original.source)
        }
    }
    @Test func blankCanvasStartsAWhiteEditableDocumentWithoutAnExistingImage() throws {
        try withController { controller,_,_ in
            controller.createBlankCanvas(activateWindow:false)
            let blank=try #require(controller.session.document)
            #expect(blank.name == "空白畫布" && blank.objects.isEmpty)
            #expect(blank.outputWidth == 1200 && blank.outputHeight == 900)

            let output=try controller.session.output(using:controller.renderer)
            let image=try ImageCodec.decode(output.data)
            let pixels=try #require(ImageCodec.context(image.width,image.height))
            pixels.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
            let rgba=try #require(pixels.data).assumingMemoryBound(to:UInt8.self)
            let count=pixels.bytesPerRow * image.height
            #expect(UnsafeBufferPointer(start:rgba,count:count).allSatisfy { $0 == 255 })

            let arrow=Annotation(tool:.arrow,points:[.init(40,60),.init(160,120)])
            try controller.session.edit("新增箭頭") { $0.objects.append(arrow) }
            #expect(controller.session.document?.objects == [arrow])
            #expect(try controller.session.output(using:controller.renderer).data != output.data)
            controller.session.undo()
            #expect(controller.session.document == blank)
        }
    }
    @Test func blankCanvasReplacementPreservesOriginalInRecoveryAndStartsFreshHistory() throws {
        try withController { controller,_,root in
            let arrow=try loadArrow(controller)
            let original=try #require(controller.session.stored())
            let originalURL=root.appendingPathComponent("原專案.capto")
            controller.projectURL=originalURL
            controller.replacementConfirmation={ alert in
                #expect(alert.messageText.contains("新增空白畫布"))
                return .alertFirstButtonReturn
            }
            controller.createBlankCanvas(activateWindow:false)
            #expect(controller.session.document == original.document)
            #expect(controller.canvas.selected == arrow.id && controller.projectURL == originalURL)

            controller.replacementConfirmation={ _ in .alertSecondButtonReturn }
            controller.createBlankCanvas(activateWindow:false)
            #expect(controller.session.document?.id != original.document.id)
            #expect(controller.session.document?.objects.isEmpty == true)
            #expect(controller.session.history?.undoName == nil && controller.session.isDirty)
            #expect(controller.canvas.selected == nil && controller.projectURL == nil)
            let recoveryURL=try #require(controller.recovery.works().first { $0.id == original.document.id }?.latest)
            let recovered=try ProjectStore().load(recoveryURL)
            #expect(recovered.document == original.document && recovered.source == original.source)
        }
    }
    @Test func cancellationProtectsFileOpenAndCaptureBeforeStarting() throws {
        try withController { controller,_,root in
            let arrow=try loadArrow(controller)
            let original=controller.session.document, source=controller.session.source
            let url=root.appendingPathComponent("incoming.png"); try source.write(to:url)
            var prompts=0
            controller.replacementConfirmation={ _ in prompts += 1; return .alertFirstButtonReturn }
            controller.openURL(url)
            controller.beginCapture(.region,toEditor:true)
            #expect(prompts == 2)
            #expect(controller.session.document == original && controller.session.source == source)
            #expect(controller.canvas.selected == arrow.id && !controller.busy)
            #expect(try controller.recovery.entries().isEmpty)
        }
    }
    @Test func failedRecoveryCannotApproveReplacementAndEmptyCanvasNeedsNoPrompt() throws {
        try withController { controller,_,root in
            #expect(try controller.prepareDocumentReplacement("貼上圖片"))
            _=try loadArrow(controller)
            let original=controller.session.document, source=controller.session.source
            let blocked=root.appendingPathComponent("blocked"); try Data([1]).write(to:blocked)
            controller.recovery=RecoveryStore(root:blocked)
            controller.replacementConfirmation={ _ in .alertSecondButtonReturn }
            #expect(throws: (any Error).self) { try controller.prepareDocumentReplacement("貼上圖片") }
            #expect(controller.session.document == original && controller.session.source == source)
        }
    }
    @Test func malformedObjectPayloadDoesNotFallBackToImage() throws {
        try withController { controller,pasteboard,_ in
            _=try loadArrow(controller)
            controller.copyImage()
            pasteboard.setData(Data("{\"version\":999}".utf8),forType:MacAnnotationClipboard.type)
            #expect(throws: (any Error).self) { try controller.annotationClipboard.read() }
            var invalid=Annotation(tool:.arrow,points:[.init(0,0),.init(1,1)])
            invalid.style.width = -1
            #expect(throws: (any Error).self) { try controller.annotationClipboard.write(invalid) }
            #expect(pasteboard.data(forType:.png) != nil)
        }
    }
}
