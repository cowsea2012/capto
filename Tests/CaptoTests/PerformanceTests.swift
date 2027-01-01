import Testing
import Foundation
import AppKit
import EditorCore
import MacPlatform
import DocumentStore
import PlatformContracts
@Suite(.serialized) struct PerformanceTests {
    @Test @MainActor func largeImageAndManyObjectsBaseline() throws {
        let begin=Date(),ctx=ImageCodec.context(4000,3000)!
        ctx.setFillColor(NSColor.lightGray.cgColor); ctx.fill(CGRect(x:0,y:0,width:4000,height:3000))
        let source=try ImageCodec.encode(ctx.makeImage()!)
        var doc=Document(name:"12MP",width:4000,height:3000)
        for i in 0..<500 { let x=Double((i*37)%3800),y=Double((i*53)%2800); doc.objects.append(Annotation(tool:.arrow,points:[.init(x,y),.init(x+100,y+120)])) }
        let renderer=MacRenderer(),renderStart=Date(); let output=try renderer.render(doc,source:source,format:.png); let renderSeconds=Date().timeIntervalSince(renderStart)
        expectEqual(output.width,4000); expectEqual(output.height,3000)
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("CaptoPerf-"+UUID().uuidString); defer { try? FileManager.default.removeItem(at:root) }
        let recovery=RecoveryStore(root:root),saveStart=Date(); try recovery.checkpoint(.init(document:doc,source:source)); try recovery.checkpoint(.init(document:doc,source:source))
        let saveSeconds=Date().timeIntervalSince(saveStart)
        print(String(format:"CAPTO_BASELINE 12MP 500 objects renderPNG=%.3fs twoRecoveryWrites=%.3fs total=%.3fs pngBytes=%d",renderSeconds,saveSeconds,Date().timeIntervalSince(begin),output.data.count))
        expectEqual(try recovery.entries().count,2)
    }
}
