import AppKit
import Testing
import EditorCore
import Application
import MacPlatform
@testable import Capto

@MainActor final class HighlightSelectionTests {
    @Test func selectionEnclosesRenderedHighlightInk() throws {
        let context=try #require(ImageCodec.context(340,280))
        context.setFillColor(NSColor.white.cgColor); context.fill(CGRect(x:0,y:0,width:340,height:280))
        let source=try ImageCodec.encode(#require(context.makeImage()))
        let strokes: [[Point]] = [
            [.init(60,120),.init(260,120)],
            [.init(160,50),.init(160,210)],
            [.init(60,60),.init(260,200)],
            [.init(60,150),.init(110,60),.init(180,210),.init(260,100)]
        ]
        for points in strokes { for width in [2.0,12,43] {
            var style=Style(); style.width=width; style.color = .pink
            let object=Annotation(tool:.highlight,points:points,style:style)
            let bounds=AnnotationInteraction.selectionBounds(object)
            var doc=Document(name:"highlight",width:340,height:280); doc.objects=[object]
            let image=try MacRenderer().renderCG(doc,source:source)
            let pixels=NSBitmapImageRep(cgImage:image)
            var colored=0
            for y in 0..<image.height { for x in 0..<image.width {
                let color=try #require(pixels.colorAt(x:x,y:y))
                if color.greenComponent < 0.95 {
                    colored+=1
                    #expect(bounds.contains(.init(Double(x)+0.5,Double(y)+0.5),padding:1))
                }
            } }
            #expect(colored > 0)
            #expect(AnnotationInteraction.bounds(object) == object.bounds)
            #expect(AnnotationInteraction.handles(object) == [bounds.corners[0],bounds.corners[2]])
            if points[0].y == points[1].y && points.count == 2 {
                #expect(abs(bounds.y-(120-width*2)) < 0.001)
                #expect(abs(bounds.height-width*4) < 0.001)
                #expect(abs(bounds.x-60) < 0.001 && abs(bounds.width-200) < 0.001)
            }
        } }
    }

    @Test func outerHandlesResizeWithoutJumpAndMovementRemainsUndoable() throws {
        _ = NSApplication.shared
        for points in [[Point(60,120),Point(260,120)], [Point(160,50),Point(160,210)],
                       [Point(60,60),Point(110,140),Point(260,200)]] {
            for handle in 0...1 {
                let session=EditorSession(), renderer=MacRenderer()
                let context=try #require(ImageCodec.context(400,300))
                context.setFillColor(NSColor.white.cgColor); context.fill(CGRect(x:0,y:0,width:400,height:300))
                let source=try #require(context.makeImage())
                try session.open(.init(data:ImageCodec.encode(source),width:400,height:300),name:"highlight")
                let object=Annotation(tool:.highlight,points:points)
                try session.edit("反白") { $0.objects.append(object) }
                let canvas=CanvasView(session:session,renderer:renderer)
                let window=NSWindow(contentRect:NSRect(x:0,y:0,width:800,height:600),styleMask:.borderless,backing:.buffered,defer:false)
                window.isReleasedWhenClosed=false; window.contentView=canvas
                defer { window.close() }
                canvas.changed={ canvas.refresh() }; canvas.refresh(); canvas.tool = .select; canvas.selected=object.id
                func event(_ type: NSEvent.EventType, _ point: Point) throws -> NSEvent {
                    try #require(NSEvent.mouseEvent(with:type,location:canvas.convert(canvas.viewPoint(point),to:nil),modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1))
                }
                let grab=AnnotationInteraction.handles(object)[handle], delta=Point(handle == 0 ? -20 : 20,handle == 0 ? -15 : 15)
                let doc=try #require(session.document)
                for turns in 0...3 { for zoom in [0.25,1.0,4.0] {
                    var transformed=doc; transformed.rotate(turns)
                    #expect(AnnotationInteraction.handle(object,at:grab,document:transformed,zoom:zoom) == handle)
                } }
                canvas.mouseDown(with:try event(.leftMouseDown,grab))
                canvas.mouseDragged(with:try event(.leftMouseDragged,grab+delta))
                canvas.mouseUp(with:try event(.leftMouseUp,grab+delta))
                let resized=try #require(session.document?.objects.first)
                let anchor=object.bounds.corners[handle == 0 ? 2 : 0]
                #expect(resized.points.contains(anchor))
                if object.bounds.width > 0 { #expect(abs(resized.bounds.width-(object.bounds.width+20)) < 0.001) }
                if object.bounds.height > 0 { #expect(abs(resized.bounds.height-(object.bounds.height+15)) < 0.001) }
                #expect(resized.style == object.style)
                session.undo(); #expect(session.document?.objects.first == object)
                session.redo(); #expect(session.document?.objects.first == resized)
                // Drag the ink itself after resizing, then restore both operations.
                canvas.refresh(); canvas.selected=object.id
                let middle=Point((resized.points[0].x+resized.points[1].x)/2,(resized.points[0].y+resized.points[1].y)/2)
                canvas.mouseDown(with:try event(.leftMouseDown,middle))
                canvas.mouseDragged(with:try event(.leftMouseDragged,middle+Point(7,9)))
                canvas.mouseUp(with:try event(.leftMouseUp,middle+Point(7,9)))
                let moved=try #require(session.document?.objects.first)
                for (actual,expected) in zip(moved.points,resized.points.map { $0+Point(7,9) }) {
                    #expect(actual.distance(to:expected) < 0.00001)
                }
                session.undo(); #expect(session.document?.objects.first == resized)
            }
        }
    }
}
