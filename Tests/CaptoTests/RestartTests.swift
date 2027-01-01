import Testing
import Foundation
import EditorCore
import PlatformContracts
import DocumentStore

final class RestartTests {
    let root=FileManager.default.temporaryDirectory.appendingPathComponent("CaptoRestartTests-"+UUID().uuidString)
    deinit { try? FileManager.default.removeItem(at:root) }

    @Test func dirtySnapshotPreservesOriginalDestinationWithoutOverwritingIt() throws {
        let files=ProjectStore(),restart=RestartStore(root:root.appendingPathComponent("Restart"))
        let originalURL=root.appendingPathComponent("原本專案.capto")
        let original=StoredProject(document:Document(name:"未完成",width:100,height:80),source:Data([1,2,3]))
        try files.save(original,preview:nil,to:originalURL)
        var edited=original; edited.document.rotate(1)
        let token=try restart.prepare(project:edited,projectURL:originalURL,isDirty:true)
        let loaded=try restart.load(token)
        expectEqual(loaded.project?.document,edited.document)
        expectEqual(loaded.project?.source,edited.source)
        expectEqual(loaded.state.projectURL,originalURL)
        #expect(loaded.state.isDirty)
        expectEqual(try files.load(originalURL).document,original.document)
        try restart.finish(token)
        expectEqual(try files.load(originalURL).document,original.document)
    }

    @Test func cleanAndBlankWorkspacesRemainDistinctAndFailurePreservesSnapshot() throws {
        let restart=RestartStore(root:root)
        let project=StoredProject(document:Document(name:"已保存",width:100,height:80),source:Data([4]))
        let token=try restart.prepare(project:project,projectURL:nil,isDirty:false)
        #expect(!(try restart.load(token).state.isDirty))
        let blank=try restart.prepare(project:nil,projectURL:nil,isDirty:false)
        #expect(try restart.load(blank).project == nil)
        var invalid=project; invalid.document.outputWidth = -1
        expectThrows(try restart.prepare(project:invalid,projectURL:nil,isDirty:true))
        expectEqual(try restart.load(token).project?.document,project.document)
        let corrupt=root.appendingPathComponent(token.uuidString).appendingPathComponent("project.capto/document.json")
        try Data("broken".utf8).write(to:corrupt)
        expectThrows(try restart.load(token))
        #expect(FileManager.default.fileExists(atPath:corrupt.path))
    }

    @Test func updateHandoffPointerKeepsSnapshotAfterCancellationAndClearsOnlyMatchingToken() throws {
        let restart=RestartStore(root:root)
        let project=StoredProject(document:Document(name:"更新前文字",width:100,height:80),source:Data([7]))
        let first=try restart.prepare(project:project,projectURL:root.appendingPathComponent("原位置.capto"),isDirty:true)
        try restart.markPendingUpdate(first)
        expectEqual(try restart.pendingUpdate(),first)
        let second=try restart.prepare(project:project,projectURL:nil,isDirty:false)
        try restart.clearPendingUpdate(second)
        expectEqual(try restart.pendingUpdate(),first)
        try restart.clearPendingUpdate(first)
        #expect(try restart.pendingUpdate() == nil)
        expectEqual(try restart.load(first).project?.document,project.document)
    }
}
