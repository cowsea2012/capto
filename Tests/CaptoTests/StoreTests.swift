import Testing
import Foundation
import EditorCore
import DocumentStore
import PlatformContracts
final class StoreTests {
    var root: URL!
    init() throws { root=FileManager.default.temporaryDirectory.appendingPathComponent("CaptoTests-"+UUID().uuidString); try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true) }
    deinit { try? FileManager.default.removeItem(at:root) }
    func project() -> StoredProject { .init(document:Document(name:"測試",width:100,height:80),source:Data([1,2,3])) }
    @Test func testAtomicReplacementRoundTrip() throws {
        let s=ProjectStore(),url=root.appendingPathComponent("test.capto"); var p=project()
        try s.save(p,preview:nil,to:url); p.document.rotate(1); try s.save(p,preview:nil,to:url)
        expectEqual(try s.load(url).document,p.document); expectEqual(try s.load(url).source,p.source)
        expectEqual(try FileManager.default.contentsOfDirectory(atPath:root.path),["test.capto"])
    }
    @Test func testFailedValidationPreservesExistingPackage() throws {
        let s=ProjectStore(),url=root.appendingPathComponent("test.capto"); var p=project(); try s.save(p,preview:nil,to:url); let before=p.document
        p.document.outputWidth = -1; expectThrows(try s.save(p,preview:nil,to:url)); expectEqual(try s.load(url).document,before)
    }
    @Test func testRejectsUnknownVersionMissingAssetAndSymlinkEscape() throws {
        let s=ProjectStore(),url=root.appendingPathComponent("test.capto"),p=project(); try s.save(p,preview:nil,to:url)
        let manifest=url.appendingPathComponent("manifest.json"),original=try Data(contentsOf:manifest)
        var json=try JSONSerialization.jsonObject(with:original) as! [String:Any]; json["version"]=999; try JSONSerialization.data(withJSONObject:json).write(to:manifest)
        expectThrows(try s.load(url)); try original.write(to:manifest)
        let asset=url.appendingPathComponent("assets/original.png"); try FileManager.default.removeItem(at:asset); expectThrows(try s.load(url))
        let outside=root.appendingPathComponent("outside.png"); try Data([9]).write(to:outside); try FileManager.default.createSymbolicLink(at:asset,withDestinationURL:outside); expectThrows(try s.load(url))
    }
    @Test func testRecoveryKeepsPreviousAndSeparatesSameNames() throws {
        let r=RecoveryStore(root:root),s=ProjectStore(); var p=project(); try r.checkpoint(p); let original=p.document
        p.document.rotate(1); try r.checkpoint(p)
        let entries=try r.entries(); expectEqual(entries.count,2)
        let previous=entries.first{$0.lastPathComponent.contains("previous")}!; expectEqual(try s.load(previous).document,original)
        let second=project(); try r.checkpoint(second); expectEqual(try r.entries().count,3)
        try r.remove(id:p.document.id); expectEqual(try r.entries().count,1)
    }
    @Test func testCorruptedLatestDoesNotReplaceGoodPrevious() throws {
        let r=RecoveryStore(root:root),s=ProjectStore(); var p=project(); try r.checkpoint(p); p.document.rotate(1); try r.checkpoint(p)
        let latest=root.appendingPathComponent(p.document.id.uuidString+".capto"); try Data("bad".utf8).write(to:latest.appendingPathComponent("document.json"))
        p.document.rotate(1); try r.checkpoint(p)
        let previous=root.appendingPathComponent(p.document.id.uuidString+".previous.capto"); expectEqual(try s.load(previous).document.quarterTurns,0); expectEqual(try s.load(latest).document.quarterTurns,2)
    }
}
