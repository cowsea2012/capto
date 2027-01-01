import Testing
import Foundation
import EditorCore
import Application
import PlatformContracts
final class CoreTests {
    @Test func testTransformsRoundTripAcrossRotationsCropsAndNonUniformResize() throws {
        for rotation in 0...3 {
            var d=Document(name:"test",width:1200,height:800); d.applyCrop(.init(x:70,y:40,width:600,height:400)); d.rotate(rotation); d.outputWidth=913; d.outputHeight=317
            for p in [Point(70,40),Point(320,230),Point(670,440)] { let actual=d.sourcePoint(d.outputPoint(p)); expectEqual(actual.x,p.x,accuracy:0.00001); expectEqual(actual.y,p.y,accuracy:0.00001) }
            try d.validated()
        }
    }
    @Test func testSequentialCropUsesCurrentScale() {
        var d=Document(name:"test",width:1000,height:600); d.outputWidth=500; d.outputHeight=300; d.rotate(1)
        d.applyCrop(.init(x:100,y:100,width:400,height:200)); expectEqual(d.outputWidth,100); expectEqual(d.outputHeight,200)
        expectEqual(d.outputPoint(.init(100,100)),Point(100,0)); d.rotate(-1); expectEqual(d.outputWidth,200)
    }
    @Test func testHistoryGroupingRedoBranchAndNoOp() {
        let original=Document(name:"test",width:400,height:300); var h=History(original), next=original
        next.objects.append(.init(tool:.arrow,points:[.init(1,2),.init(90,80)])); h.commit("箭頭",next); h.commit("不變",next)
        expectEqual(h.undoName,"箭頭"); h.undo(); expectEqual(h.document,original); expectEqual(h.redoName,"箭頭"); h.redo(); expectEqual(h.document,next)
        h.undo(); var branch=original; branch.rotate(1); h.commit("旋轉",branch); expectNil(h.redoName)
    }
    @Test func testHitTestingDoesNotSelectEmptyArrowBoundingBox() {
        let arrow=Annotation(tool:.arrow,points:[.init(0,0),.init(100,100)])
        expectTrue(arrow.hit(.init(50,50),tolerance:2)); expectFalse(arrow.hit(.init(0,100),tolerance:2))
    }
    @Test func testAllToolsRoundTripAndInvalidModel() throws {
        var d=Document(name:"測試",width:200,height:100)
        for tool in Tool.allCases where tool != .select && tool != .crop { var o=Annotation(tool:tool,points:[.init(1,2),.init(20,30)]); o.text="繁體中文\n第二行"; d.objects.append(o) }
        let restored=try JSONDecoder().decode(Document.self,from:JSONEncoder().encode(d)); expectEqual(restored,d); try restored.validated()
        d.outputWidth=Int.max; expectThrows(try d.validated())
        d.outputWidth=100; d.objects[0].points[0].x = .infinity; expectThrows(try d.validated())
    }
    @Test @MainActor func testRejectedEditPreservesSessionAndSource() throws {
        let s=EditorSession(); try s.open(.init(data:Data([1,2,3]),width:100,height:100),name:"test")
        let before=s.document; expectThrows(try s.edit("無效"){$0.outputHeight=0}); expectEqual(s.document,before); expectEqual(s.source,Data([1,2,3])); expectNil(s.history?.undoName)
    }
}
