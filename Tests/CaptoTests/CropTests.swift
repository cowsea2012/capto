import Testing
import EditorCore

final class CropTests {
    @Test func allEightHandlesResizeOnlyTheirVisibleEdges() {
        let doc=Document(name:"crop",width:1000,height:800)
        for handle in CropSelection.Handle.allCases {
            var crop=CropSelection(document:doc); crop.draw(from:.init(200,200),to:.init(800,600))
            crop.resize(handle,to:.init(450,350))
            let left=[CropSelection.Handle.topLeft,.left,.bottomLeft].contains(handle)
            let right=[CropSelection.Handle.topRight,.right,.bottomRight].contains(handle)
            let top=[CropSelection.Handle.topLeft,.top,.topRight].contains(handle)
            let bottom=[CropSelection.Handle.bottomLeft,.bottom,.bottomRight].contains(handle)
            #expect(crop.rect.x == (left ? 450 : 200))
            #expect(crop.rect.y == (top ? 350 : 200))
            #expect(crop.rect.x+crop.rect.width == (right ? 450 : 800))
            #expect(crop.rect.y+crop.rect.height == (bottom ? 350 : 600))
        }
    }
    @Test func movingAndNumericSizingStayInsideImageWithoutChangingMoveSize() {
        var crop=CropSelection(document:Document(name:"crop",width:1000,height:800))
        crop.draw(from:.init(200,200),to:.init(800,600)); crop.move(by:.init(-500,900))
        #expect(crop.rect == Rect(x:0,y:400,width:600,height:400))
        crop.setSize(width:9999,height:700)
        #expect(crop.rect == Rect(x:0,y:100,width:1000,height:700))
        crop.resize(.topLeft,to:.init(5000,5000))
        #expect(crop.rect.width == 1 && crop.rect.height == 1)
        let valid=crop; crop.setSize(width:.nan,height:.infinity)
        #expect(crop == valid)
    }
    @Test func visibleCropMatchesAppliedSizeAfterEveryRotationAndScale() throws {
        for turns in 0...3 { for size in [Point(320,180),Point(1600,2400)] {
            var doc=Document(name:"crop",width:1200,height:800)
            doc.applyCrop(.init(x:100,y:100,width:600,height:400)); doc.rotate(turns)
            doc.outputWidth=Int(size.x); doc.outputHeight=Int(size.y)
            var crop=CropSelection(document:doc)
            crop.draw(from:.init(20,30),to:.init(size.x-40,size.y-60))
            let source=crop.sourceRect(in:doc)
            let original=doc
            doc.applyCrop(source); try doc.validated()
            #expect(doc.outputWidth == Int(crop.rect.width))
            #expect(doc.outputHeight == Int(crop.rect.height))
            // No source objects or raster coordinates are rewritten by preview or crop.
            #expect(doc.objects == original.objects)
            var tiny=CropSelection(document:doc); tiny.setSize(width:1,height:1)
            doc.applyCrop(tiny.sourceRect(in:doc)); try doc.validated()
            #expect(doc.outputWidth == Int(tiny.rect.width))
            #expect(doc.outputHeight == Int(tiny.rect.height))
        } }
    }
    @Test func previewDoesNotTouchHistoryAndApplyIsOneUndoStep() {
        let doc=Document(name:"crop",width:1000,height:800)
        var history=History(doc), crop=CropSelection(document:doc)
        for x in 20...200 { crop.resize(.left,to:.init(Double(x),0)) }
        #expect(history.document == doc && history.undoName == nil)
        var applied=doc; applied.applyCrop(crop.sourceRect(in:doc))
        history.commit("裁剪",applied)
        history.undo(); #expect(history.document == doc && history.undoName == nil)
        history.redo(); #expect(history.document == applied)
    }
}
