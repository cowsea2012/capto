import AppKit
import Testing
import EditorCore
import Application
import MacPlatform
import DocumentStore
import PlatformContracts
@testable import Capto

@MainActor final class CanvasExpansionTests {
    private func fixture(_ body: (EditorSession, CanvasView, NSWindow) throws -> Void) throws {
        _ = NSApplication.shared
        let session=EditorSession(), renderer=MacRenderer()
        let ctx=try #require(ImageCodec.context(200,80))
        ctx.setFillColor(NSColor.red.cgColor); ctx.fill(CGRect(x:0,y:0,width:200,height:80))
        try session.open(.init(data:ImageCodec.encode(#require(ctx.makeImage())),width:200,height:80),name:"expansion")
        let canvas=CanvasView(session:session,renderer:renderer)
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:800,height:600),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false; window.contentView=canvas
        canvas.changed={ canvas.refresh() }; canvas.refresh()
        defer { window.close() }
        try body(session,canvas,window)
    }
    private func event(_ type: NSEvent.EventType, _ point: Point, canvas: CanvasView, window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with:type,location:canvas.convert(canvas.viewPoint(point),to:nil),modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1))
    }
    @Test(arguments: Tool.available) func surroundClickFocusesWholeImageWithoutCreatingAnnotation(_ tool: Tool) throws {
        try fixture { session,canvas,window in
            let arrow=Annotation(tool:.arrow,points:[.init(40,30),.init(130,50)])
            try session.edit("新增箭頭") { $0.objects.append(arrow) }
            canvas.tool=tool; canvas.selected=arrow.id; canvas.refresh()
            let before=session.document, undo=session.history?.undoName
            let outside=Point(-24,-24)
            canvas.mouseDown(with:try event(.leftMouseDown,outside,canvas:canvas,window:window))
            #expect(canvas.draftDocument == nil)
            canvas.mouseUp(with:try event(.leftMouseUp,outside,canvas:canvas,window:window))
            #expect(window.firstResponder === canvas)
            #expect(canvas.selected == nil && session.document == before && session.history?.undoName == undo)
            var copies=0
            canvas.copySelection={ #expect(canvas.selected == nil); copies+=1 }
            canvas.copy(nil); #expect(copies == 1)
            #expect(canvas.subviews.isEmpty)
        }
    }
    @Test func surroundClickFinishesTextAndClearsSelection() throws {
        try fixture { session,canvas,window in
            canvas.tool = .text
            canvas.beginTextEditing(id:nil,point:.init(20,20),tool:.text)
            let editor=try #require(canvas.subviews.first?.subviews.first as? NSTextView)
            editor.string="A"
            let outside=Point(-24,-24)
            canvas.mouseDown(with:try event(.leftMouseDown,outside,canvas:canvas,window:window))
            canvas.mouseUp(with:try event(.leftMouseUp,outside,canvas:canvas,window:window))
            #expect(session.document?.objects.count == 1 && session.document?.objects.first?.text == "A")
            #expect(canvas.selected == nil && window.firstResponder === canvas && canvas.subviews.isEmpty)
            // The text tool still starts editing normally inside the image.
            canvas.mouseDown(with:try event(.leftMouseDown,.init(150,50),canvas:canvas,window:window))
            #expect(window.firstResponder is NSTextView)
        }
    }
    @Test(arguments: [Tool.line,.rectangle,.roundedRectangle,.ellipse,.pen,.highlight]) func outsideDrawingStillStartsOnDrag(_ tool: Tool) throws {
        try fixture { session,canvas,window in
            canvas.tool=tool
            let start=Point(-24,-24), end=Point(130,50)
            canvas.mouseDown(with:try event(.leftMouseDown,start,canvas:canvas,window:window))
            #expect(canvas.draftDocument == nil)
            canvas.mouseDragged(with:try event(.leftMouseDragged,end,canvas:canvas,window:window))
            #expect(canvas.draftDocument != nil)
            canvas.mouseUp(with:try event(.leftMouseUp,end,canvas:canvas,window:window))
            #expect(session.document?.objects.count == 1 && session.document!.crop.x < 0)
        }
    }
    @Test func surroundPaddingAndCheckerboardStayOutsideOutput() throws {
        try fixture { session,canvas,_ in
            canvas.zoom=4; canvas.resizeCanvas()
            let rect=canvas.imageRect
            #expect(rect.minX >= 48 && rect.minY >= 48)
            #expect(canvas.bounds.maxX-rect.maxX >= 48 && canvas.bounds.maxY-rect.maxY >= 48)
            let before=session.document, source=session.source
            let bitmap=try #require(canvas.bitmapImageRepForCachingDisplay(in:canvas.bounds))
            canvas.cacheDisplay(in:canvas.bounds,to:bitmap)
            let scale=CGFloat(bitmap.pixelsWide)/canvas.bounds.width
            let x=Int((rect.minX-48)*scale), y=Int((rect.minY+20)*scale)
            let colors=try (0..<Int(48*scale)).map { try #require(bitmap.colorAt(x:x+$0,y:y)?.usingColorSpace(.sRGB)) }
            let shades=colors.map(\.redComponent)
            // Color-managed calibrated gray may convert differently across displays.
            #expect(shades.max()!-shades.min()! > 0.04 && shades.max()!-shades.min()! < 0.16)
            #expect(abs(shades[0]-shades[Int(24*scale)]) > 0.04)
            #expect(colors.contains { $0.redComponent > 0.93 })
            #expect(colors.allSatisfy { $0.redComponent > 0.8 })
            let output=try session.output(using:canvas.renderer)
            #expect(output.width == 200 && output.height == 80 && session.document == before && session.source == source)
            if let directory=ProcessInfo.processInfo.environment["CAPTO_PREVIEW_DIRECTORY"] {
                try #require(bitmap.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:directory).appendingPathComponent("canvas-surround.png"))
            }
        }
    }
    @Test(arguments:0...3) func outsideArrowShowsStablePreviewAndCommitsSingleUndo(_ turns: Int) throws {
        try fixture { session,canvas,window in
            try session.edit("旋轉") { $0.rotate(turns) }; canvas.refresh()
            let before=try #require(session.document), source=session.source
            let start=Point(40,-100), end=Point(130,50), anchor=canvas.viewPoint(.init(0,0))
            canvas.mouseDown(with:try event(.leftMouseDown,start,canvas:canvas,window:window))
            canvas.mouseDragged(with:try event(.leftMouseDragged,end,canvas:canvas,window:window))
            let live=try #require(canvas.draftDocument)
            #expect(live.crop.y < -100 && live.imageClip == before.crop)
            #expect(session.document == before && session.source == source)
            #expect(canvas.viewPoint(.init(0,0)) == anchor)
            let rect=canvas.previewRect(for:live)
            #expect(rect.contains(canvas.viewPoint(start)) && rect.contains(canvas.viewPoint(end)))
            // Exercise actual AppKit drawing, including the enlarged preview path.
            let bitmap=try #require(canvas.bitmapImageRepForCachingDisplay(in:canvas.bounds))
            canvas.cacheDisplay(in:canvas.bounds,to:bitmap)
            canvas.mouseUp(with:try event(.leftMouseUp,end,canvas:canvas,window:window))
            let expanded=try #require(session.document)
            #expect(expanded.crop == live.crop && expanded.objects.count == 1)
            #expect(session.history?.undoName == "新增箭頭")
            #expect(expanded.objects[0].points == [start,end])
            session.undo(); #expect(session.document == before && session.source == source)
            session.redo(); #expect(session.document == expanded)
        }
    }
    @Test func outsideClicksShortArrowsReturnDragAndEscapePreserveRedo() throws {
        try fixture { session,canvas,window in
            let before=try #require(session.document)
            try session.edit("旋轉") { $0.rotate(1) }; session.undo(); canvas.refresh()
            let start=Point(50,-100)
            for end in [start, start+Point(4,0)] {
                canvas.mouseDown(with:try event(.leftMouseDown,start,canvas:canvas,window:window))
                canvas.mouseDragged(with:try event(.leftMouseDragged,end,canvas:canvas,window:window))
                #expect(canvas.draftDocument == nil)
                canvas.mouseUp(with:try event(.leftMouseUp,end,canvas:canvas,window:window))
                #expect(session.document == before && session.history?.redoName == "旋轉")
            }
            canvas.mouseDown(with:try event(.leftMouseDown,start,canvas:canvas,window:window))
            canvas.mouseDragged(with:try event(.leftMouseDragged,.init(150,50),canvas:canvas,window:window))
            #expect(canvas.draftDocument != nil)
            canvas.mouseUp(with:try event(.leftMouseUp,start,canvas:canvas,window:window))
            #expect(session.document == before && session.history?.redoName == "旋轉")
            canvas.mouseDown(with:try event(.leftMouseDown,start,canvas:canvas,window:window))
            canvas.mouseDragged(with:try event(.leftMouseDragged,.init(150,50),canvas:canvas,window:window))
            canvas.keyDown(with:try #require(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53)))
            #expect(canvas.draftDocument == nil && session.document == before && session.history?.redoName == "旋轉")
        }
    }
    @Test func movingExistingEndpointExpandsAndDeletingDoesNotShrink() throws {
        try fixture { session,canvas,window in
            let arrow=Annotation(tool:.arrow,points:[.init(40,30),.init(130,50)])
            try session.edit("新增箭頭") { $0.objects.append(arrow) }; canvas.selected=arrow.id; canvas.refresh()
            let before=session.document, end=Point(260,160)
            canvas.mouseDown(with:try event(.leftMouseDown,arrow.points[1],canvas:canvas,window:window))
            canvas.mouseDragged(with:try event(.leftMouseDragged,end,canvas:canvas,window:window))
            canvas.mouseUp(with:try event(.leftMouseUp,end,canvas:canvas,window:window))
            let after=try #require(session.document)
            #expect(after.outputWidth>200 && after.outputHeight>160 && after.objects[0].points[1] == end)
            session.undo(); #expect(session.document == before)
            session.redo(); canvas.deleteSelected()
            #expect(session.document?.objects.isEmpty == true && session.document?.crop == after.crop)
        }
    }
    @Test func expandedTransformsKeepScaleAndProtectLimitsAtomically() throws {
        for turns in 0...3 {
            var doc=Document(name:"transform",width:200,height:80)
            doc.rotate(turns); doc.outputWidth*=2; doc.outputHeight*=3
            let sx=Double(doc.outputWidth)/doc.rotatedSize.x, sy=Double(doc.outputHeight)/doc.rotatedSize.y
            doc.expandCanvas(toInclude:.init(x:-20,y:-40,width:300,height:180))
            try doc.validated()
            #expect(Double(doc.outputWidth)/doc.rotatedSize.x == sx)
            #expect(Double(doc.outputHeight)/doc.rotatedSize.y == sy)
            for p in doc.crop.corners { #expect(doc.sourcePoint(doc.outputPoint(p)).distance(to:p)<0.000001) }
        }
        let session=EditorSession(); try session.open(.init(data:Data([1]),width:200,height:80),name:"limit")
        let before=session.document
        #expect(throws:(any Error).self) { try session.edit("oversized") { $0.expandCanvas(toInclude:.init(x:-16000,y:-16000,width:32000,height:32000)) } }
        #expect(session.document == before && session.history?.undoName == nil && session.source == Data([1]))
        var malformed=try #require(before); malformed.imageClip = .init(x:-1,y:0,width:10,height:10)
        #expect(throws:(any Error).self) { try malformed.validated() }
    }
    @Test func legacyAndExpandedProjectsRecoveryRoundTripWithoutChangingSource() throws {
        try fixture { session,_,_ in
            let legacy=try #require(session.document), enc=JSONEncoder(), dec=JSONDecoder()
            let bytes=try enc.encode(legacy)
            #expect(!String(decoding:bytes,as:UTF8.self).contains("imageClip"))
            #expect(try dec.decode(Document.self,from:bytes) == legacy)
            try session.edit("擴充") { $0.expandCanvas(toInclude:.init(x:-30,y:-80,width:300,height:200)) }
            let project=try #require(session.stored()), root=FileManager.default.temporaryDirectory.appendingPathComponent("CaptoExpansion-"+UUID().uuidString)
            defer { try? FileManager.default.removeItem(at:root) }
            let url=root.appendingPathComponent("expanded.capto"), store=ProjectStore()
            try store.save(project,preview:nil,to:url)
            let manifestURL=url.appendingPathComponent("manifest.json")
            let manifestBytes=try Data(contentsOf:manifestURL)
            var manifest=try #require(JSONSerialization.jsonObject(with:manifestBytes) as? [String:Any])
            #expect(manifest["version"] as? Int == 2)
            manifest["version"]=1; try JSONSerialization.data(withJSONObject:manifest).write(to:manifestURL)
            #expect(throws:(any Error).self) { try store.load(url) }
            try manifestBytes.write(to:manifestURL)
            let reopened=try store.load(url)
            #expect(reopened.document == project.document && reopened.source == project.source)
            let recovery=RecoveryStore(root:root.appendingPathComponent("recovery"))
            try recovery.checkpoint(project)
            let restored=try store.load(#require(recovery.entries().first))
            #expect(restored.document == project.document && restored.source == project.source)
        }
    }
    @Test func extendedPNGAndJPEGHaveWhiteMarginsPreserveAlphaAndDoNotRevealCroppedImage() throws {
        let context=try #require(ImageCodec.context(100,100))
        context.setFillColor(NSColor.red.cgColor); context.fill(CGRect(x:0,y:0,width:25,height:100))
        let source=try ImageCodec.encode(#require(context.makeImage()))
        var doc=Document(name:"alpha",width:100,height:100)
        doc.applyCrop(.init(x:25,y:25,width:50,height:50))
        doc.expandCanvas(toInclude:.init(x:0,y:0,width:100,height:100))
        let renderer=MacRenderer()
        let png=try renderer.render(doc,source:source,format:.png), jpeg=try renderer.render(doc,source:source,format:.jpeg)
        #expect(png.width == 100 && png.height == 100 && jpeg.width == 100 && jpeg.height == 100)
        let bitmap=NSBitmapImageRep(cgImage:try ImageCodec.decode(png.data))
        let margin=try #require(bitmap.colorAt(x:10,y:50)?.usingColorSpace(.sRGB))
        #expect(margin.redComponent>0.99 && margin.greenComponent>0.99 && margin.blueComponent>0.99 && margin.alphaComponent>0.99)
        #expect(bitmap.colorAt(x:50,y:50)?.alphaComponent == 0)
        // Cropping again must not expose these pixels on the next expansion.
        doc.applyCrop(.init(x:40,y:40,width:20,height:20))
        doc.expandCanvas(toInclude:.init(x:0,y:0,width:100,height:100))
        let second=NSBitmapImageRep(cgImage:try renderer.renderCG(doc,source:source))
        #expect(second.colorAt(x:30,y:50)?.alphaComponent == 1)
        #expect(second.colorAt(x:50,y:50)?.alphaComponent == 0)
        doc.applyCrop(.init(x:0,y:0,width:10,height:10)); try doc.validated()
        #expect(doc.imageClip?.width == 0)
        #expect(try renderer.renderCG(doc,source:source).width == 10)
    }
}
