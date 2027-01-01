import Testing
import AppKit
import EditorCore
import MacPlatform

final class InteractionTests {
    @Test func arrowCreationThresholdUsesVisibleDistanceThroughTransforms() {
        for turns in 0...3 { for zoom in [0.05,0.25,1.0,4.0] {
            var d=Document(name:"gesture",width:1200,height:800)
            d.applyCrop(.init(x:100,y:100,width:900,height:600)); d.rotate(turns)
            d.outputWidth=1500; d.outputHeight=500
            let start=d.outputPoint(.init(300,300))
            for distance in [0.0,1,3,7.9,8.1,20] {
                let end=start + Point(distance/zoom,0)
                let o=Annotation(tool:.arrow,points:[d.sourcePoint(start),d.sourcePoint(end)])
                #expect(AnnotationInteraction.canCreateArrow(o,document:d,zoom:zoom) == (distance >= 8))
            }
        } }
    }
    @Test func arrowsTaperAndShortWideArrowsRemainProportional() {
        for end in [Point(500,100),Point(100,500),Point(-300,-200)] {
            for width in [1.0,6,40] {
                var o=Annotation(tool:.arrow,points:[.init(100,100),end]); o.style.width=width
                let points=AnnotationInteraction.arrowPoints(o)
                let tail=points[0].distance(to:points[6]), shoulder=points[1].distance(to:points[5])
                #expect(tail < shoulder*0.2)
                #expect(points[3] == end)
                #expect(points.allSatisfy{AnnotationInteraction.bounds(o).contains($0,padding:0.00001)})
            }
        }
        var short=Annotation(tool:.arrow,points:[.init(10,10),.init(18,10)]); short.style.width=100
        #expect(AnnotationInteraction.bounds(short).height < 8)
        short.points[1]=short.points[0]
        #expect(AnnotationInteraction.arrowPoints(short).isEmpty)
    }
    @Test @MainActor func toolCursorsHaveVisibleArtworkAndDrawingHotspots() throws {
        for tool in Tool.allCases where tool != .select {
            let cursor=ToolCursor.make(tool:tool,color:.pink,stamp:"✓")
            #expect(cursor.hotSpot == NSPoint(x:7,y:29))
            let data=try #require(cursor.image.tiffRepresentation)
            let bitmap=try #require(NSBitmapImageRep(data:data))
            #expect(bitmap.pixelsWide >= 40)
            #expect((0..<bitmap.pixelsWide).contains { x in
                (0..<bitmap.pixelsHigh).contains { y in (bitmap.colorAt(x:x,y:y)?.alphaComponent ?? 0)>0.5 }
            })
            if let folder=ProcessInfo.processInfo.environment["CAPTO_CURSOR_PREVIEW_DIR"] {
                let png=try #require(bitmap.representation(using:.png,properties:[:]))
                try png.write(to:URL(fileURLWithPath:folder).appendingPathComponent(tool.rawValue+".png"))
            }
        }
    }

    @Test func narrowLinesKeepViewPointHitTargetsThroughTransforms() {
        let line=Annotation(tool:.line,points:[.init(200,200),.init(600,200)])
        for turns in 0...3 {
            for zoom in [0.05,0.25,1.0,4.0] {
                var d=Document(name:"hit",width:1200,height:800)
                d.applyCrop(.init(x:100,y:100,width:900,height:600)); d.rotate(turns)
                d.outputWidth=1500; d.outputHeight=500
                let mid=d.outputPoint(.init(400,200)), end=d.outputPoint(.init(600,200))
                let offset=turns%2 == 0 ? Point(0,8/zoom) : Point(8/zoom,0)
                #expect(AnnotationInteraction.hit(line,at:d.sourcePoint(mid+offset),document:d,zoom:zoom))
                #expect(AnnotationInteraction.handle(line,at:d.sourcePoint(end+offset),document:d,zoom:zoom) == 1)
                let far=turns%2 == 0 ? Point(0,100/zoom) : Point(100/zoom,0)
                #expect(!AnnotationInteraction.hit(line,at:d.sourcePoint(mid+far),document:d,zoom:zoom))
            }
        }
    }
    @Test func arrowHeadIsSelectableWithoutSelectingEmptyBoundingBox() {
        let d=Document(name:"hit",width:800,height:600)
        var arrow=Annotation(tool:.arrow,points:[.init(100,100),.init(500,400)]); arrow.style.width=40
        let wing=AnnotationInteraction.arrowPoints(arrow)[2]
        #expect(AnnotationInteraction.hit(arrow,at:wing,document:d,zoom:1))
        #expect(!AnnotationInteraction.hit(arrow,at:.init(100,400),document:d,zoom:1))
    }
    @Test func hollowShapesLeaveTheirInteriorAvailableForDrawing() {
        let d=Document(name:"hit",width:800,height:600)
        for tool in [Tool.rectangle,.roundedRectangle,.ellipse] {
            var o=Annotation(tool:tool,points:[.init(100,100),.init(600,500)])
            #expect(!AnnotationInteraction.hit(o,at:.init(350,300),document:d,zoom:1))
            #expect(AnnotationInteraction.hit(o,at:.init(350,100),document:d,zoom:1))
            o.style.filled=true
            #expect(AnnotationInteraction.hit(o,at:.init(350,300),document:d,zoom:1))
        }
    }
    @Test @MainActor func textHitBoundsUseActualMultilineTypography() {
        var o=Annotation(tool:.text,points:[.init(30,40)]); o.text="iiii\n繁體中文"
        let size=(o.text as NSString).size(withAttributes:AnnotationInteraction.textAttributes(o.style))
        expectEqual(AnnotationInteraction.bounds(o).width,Double(size.width),accuracy:0.001)
        expectEqual(AnnotationInteraction.bounds(o).height,Double(size.height),accuracy:0.001)
        o.text="iiii"
        #expect(AnnotationInteraction.bounds(o).width < o.bounds.width)
    }
}
