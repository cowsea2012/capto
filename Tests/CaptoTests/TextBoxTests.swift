import Testing
import AppKit
import EditorCore
import MacPlatform

@MainActor final class TextBoxTests {
    @Test func boxResizeFitsWrappedChineseAndEnglishAtEveryCorner() throws {
        var original=Annotation(tool:.text,points:[.init(100,100)])
        original.text="文字會自動適應大小\nEnglish words and averylongunbrokentextvalue"
        let bounds=AnnotationInteraction.bounds(original)
        for corner in 0..<4 {
            let anchor=bounds.corners[(corner+2)%4]
            let left=corner == 0 || corner == 3, top=corner == 0 || corner == 1
            let resized=TextLayout.resizing(original,corner:corner,to:anchor + Point(left ? -220 : 220,top ? -130 : 130))
            let box=try #require(resized.textBox), content=try #require(TextLayout.contentRect(resized))
            let measured=TextLayout.measured(resized.text,fontSize:resized.style.fontSize,width:content.width)
            #expect(measured.width<=content.width && measured.height<=content.height)
            #expect(box.corners[(corner+2)%4] == anchor)
            #expect(AnnotationInteraction.handles(resized).count == 4)
            var doc=Document(name:"text",width:2000,height:2000); doc.objects=[resized]; try doc.validated()
        }
    }
    @Test func largerBoxGrowsFontAndEditingRefitsWithoutMovingBox() throws {
        var text=Annotation(tool:.text,points:[.init(20,20),.init(220,120)])
        text.text="Hello 文字"
        let small=TextLayout.fitted(text)
        let large=TextLayout.resizing(small,corner:2,to:.init(420,220))
        #expect(large.style.fontSize>small.style.fontSize*1.8)
        var edited=large; edited.text=String(repeating:"更多文字 Longer text ",count:20)
        edited=TextLayout.fitted(edited)
        #expect(edited.textBox == large.textBox)
        #expect(edited.style.fontSize<large.style.fontSize)
        let content=try #require(TextLayout.contentRect(edited))
        #expect(TextLayout.measured(edited.text,fontSize:edited.style.fontSize,width:content.width).height<=content.height)
    }
    @Test func boxPersistsAndHitHandlesFollowRotationAndZoom() throws {
        var text=Annotation(tool:.text,points:[.init(100,100),.init(320,240)]); text.text="兩行\n文字"
        text=TextLayout.fitted(text)
        var doc=Document(name:"text",width:800,height:600); doc.objects=[text]
        let restored=try JSONDecoder().decode(Document.self,from:JSONEncoder().encode(doc))
        #expect(restored == doc)
        for turns in 0...3 { for zoom in [0.1,1.0,4.0] {
            var transformed=doc; transformed.rotate(turns); transformed.outputWidth=1200; transformed.outputHeight=400
            for (index,p) in text.bounds.corners.enumerated() {
                #expect(AnnotationInteraction.handle(text,at:p,document:transformed,zoom:zoom) == index)
            }
            #expect(AnnotationInteraction.hit(text,at:.init(200,180),document:transformed,zoom:zoom))
        } }
    }
    @Test func legacyTextAndStampStayReadableButStampIsNotAnAvailableTool() throws {
        var legacy=Annotation(tool:.text,points:[.init(10,20)]); legacy.text="old text"
        #expect(TextLayout.fitted(legacy) == legacy)
        #expect(!Tool.available.contains(.stamp))
        let stamp=Annotation(tool:.stamp,points:[.init(30,40)])
        var doc=Document(name:"legacy",width:800,height:600); doc.objects=[legacy,stamp]
        #expect(!AnnotationInteraction.hit(stamp,at:.init(30,40),document:doc,zoom:1))
        #expect(AnnotationInteraction.handles(stamp).isEmpty)
        #expect(try JSONDecoder().decode(Document.self,from:JSONEncoder().encode(doc)) == doc)
        try doc.validated()
    }
    @Test func rendererKeepsFittedTextInsideItsBox() throws {
        let source=try ImageCodec.encode(ImageCodec.context(260,200)!.makeImage()!)
        var text=Annotation(tool:.text,points:[.init(40,40),.init(220,160)])
        text.text="繁體中文 English\n自動適應"; text=TextLayout.fitted(text)
        var doc=Document(name:"render",width:260,height:200); doc.objects=[text]
        let output=try MacRenderer().renderCG(doc,source:source)
        let context=ImageCodec.context(260,200)!; context.draw(output,in:CGRect(x:0,y:0,width:260,height:200))
        let bytes=context.data!.assumingMemoryBound(to:UInt8.self)
        var visible=0,outside=0
        for y in 0..<200 { for x in 0..<260 where bytes[(y*260+x)*4+3]>0 {
            visible += 1
            if x<40 || x>=220 || y<40 || y>=160 { outside += 1 }
        } }
        #expect(visible>100 && outside == 0)
    }
}
