import AppKit
import Testing
import EditorCore
import DocumentStore
import MacPlatform
import PlatformContracts
@testable import Capto

final class RecoveryRetentionTests {
    let root=FileManager.default.temporaryDirectory.appendingPathComponent("CaptoRetention-"+UUID().uuidString)
    deinit { try? FileManager.default.removeItem(at:root) }
    func project() -> StoredProject { .init(document:Document(name:"相同名稱",width:100,height:80),source:Data([1,2,3])) }
    func age(_ id: UUID, _ age: TimeInterval) throws {
        for suffix in [".capto",".previous.capto"] {
            let url=root.appendingPathComponent(id.uuidString+suffix)
            if FileManager.default.fileExists(atPath:url.path) {
                try FileManager.default.setAttributes([.modificationDate:Date(timeIntervalSince1970:age)],ofItemAtPath:url.path)
            }
        }
    }
    @Test func twentyWorksKeepBothVersionsAndEvictOldestIncludingPrevious() throws {
        let recovery=RecoveryStore(root:root)
        var originals: [StoredProject]=[]
        for n in 1...20 {
            var p=project(); originals.append(p)
            try recovery.checkpoint(p,preview:Data([UInt8(n)]))
            p.document.rotate(1); try recovery.checkpoint(p,preview:Data([UInt8(n+1)]))
            try age(p.document.id,Double(n))
        }
        #expect(try recovery.works().count == 20)
        #expect(try recovery.entries().count == 40)
        var touched=originals[0]; touched.document.rotate(2)
        try recovery.checkpoint(touched)
        let new=project(); try recovery.checkpoint(new)
        let ids=try recovery.works().map(\.id)
        #expect(ids.count == 20 && ids.contains(new.document.id) && ids.contains(touched.document.id))
        #expect(!ids.contains(originals[1].document.id))
        #expect(!FileManager.default.fileExists(atPath:root.appendingPathComponent(originals[1].document.id.uuidString+".previous.capto").path))
    }
    @Test func existingOverflowPreviousOnlyCorruptionAndUnrelatedFilesAreHandled() throws {
        let unlimited=RecoveryStore(root:root,maximumWorks:30)
        for n in 1...23 { let p=project(); try unlimited.checkpoint(p); try age(p.document.id,Double(n)) }
        let orphan=project(); try unlimited.checkpoint(orphan); try age(orphan.document.id,24)
        let current=root.appendingPathComponent(orphan.document.id.uuidString+".capto")
        try FileManager.default.moveItem(at:current,to:root.appendingPathComponent(orphan.document.id.uuidString+".previous.capto"))
        let unrelated=root.appendingPathComponent("user-saved.capto")
        try ProjectStore().save(project(),preview:nil,to:unrelated)
        let corrupt=project(); try unlimited.checkpoint(corrupt)
        try Data("bad".utf8).write(to:root.appendingPathComponent(corrupt.document.id.uuidString+".capto/document.json"))
        let bounded=RecoveryStore(root:root); try bounded.enforceLimit()
        let works=try bounded.works()
        #expect(works.count == 20 && works.first?.id == corrupt.document.id)
        #expect(works.first { $0.id == orphan.document.id }?.previous == nil)
        #expect(FileManager.default.fileExists(atPath:unrelated.path))
        for work in works { try bounded.remove(id:work.id) }
        #expect(try bounded.works().isEmpty)
        #expect(FileManager.default.fileExists(atPath:unrelated.path))
    }
    @Test func failedCheckpointDoesNotEvictAndPreviewMovesWithPrevious() throws {
        let recovery=RecoveryStore(root:root,maximumWorks:1), store=ProjectStore()
        var first=project(); try recovery.checkpoint(first,preview:Data([8]))
        first.document.rotate(1); try recovery.checkpoint(first,preview:Data([9]))
        let work=try #require(try recovery.works().first)
        #expect(try store.preview(at:work.latest) == Data([9]))
        #expect(try store.preview(at:#require(work.previous)) == Data([8]))
        var invalid=project(); invalid.document.outputWidth = -1
        #expect(throws:(any Error).self) { try recovery.checkpoint(invalid) }
        #expect(try recovery.works().map(\.id) == [first.document.id])
        let outside=root.deletingLastPathComponent().appendingPathComponent("CaptoOutside-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:outside) }
        try store.save(project(),preview:nil,to:outside)
        let linkID=UUID()
        try FileManager.default.createSymbolicLink(at:root.appendingPathComponent(linkID.uuidString+".capto"),withDestinationURL:outside)
        try recovery.remove(id:linkID)
        #expect(try store.load(outside).source == Data([1,2,3]))
        #expect(try recovery.works().count == 1)
    }
}

@MainActor final class RecoveryIndexTests {
    @Test func indexPreservesCanvasSupportsConfirmedBatchDeleteAndDoesNotRecreateDeletedWork() throws {
        _=NSApplication.shared
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("CaptoIndex-"+UUID().uuidString)
        let c=AppController(); c.recovery=RecoveryStore(root:root); c.buildWindow()
        defer { c.recoveryTimer?.invalidate(); c.showEditorPage(); c.window.delegate=nil; c.window.close(); try? FileManager.default.removeItem(at:root) }
        c.loadFixture()
        let original=try #require(c.session.document), source=c.session.source
        c.showRecoveryIndex(activateWindow:false)
        #expect(!c.recoveryIndex.isHidden)
        #expect(c.session.document == original && c.session.source == source)
        #expect(c.recoveryIndex.items.count == 1)
        let work=try #require(c.recoveryIndex.items.first?.work)
        let preview=try ProjectStore().preview(at:work.latest)
        #expect(try ImageCodec.decode(preview).width <= 480)
        c.recoveryIndex.selectAllWorks(); #expect(c.recoveryIndex.selected == [original.id])
        c.recoveryDeletionConfirmation={ alert in
            #expect(alert.buttons[0].title == "取消" && alert.buttons[0].keyEquivalent == "\r")
            #expect(alert.informativeText.contains("上一版")); return .alertFirstButtonReturn
        }
        c.recoveryIndex.deleteSelection()
        #expect(try c.recovery.works().count == 1)
        c.recoveryDeletionConfirmation={ _ in .alertSecondButtonReturn }
        c.recoveryIndex.deleteEverything()
        #expect(try c.recovery.works().isEmpty && c.recoveryIndex.items.isEmpty)
        #expect(c.session.document == original && c.session.source == source)
        #expect(c.checkpoint())
        #expect(try c.recovery.works().isEmpty)
        c.showEditorPage(); #expect(c.recoveryIndex.isHidden)
        try c.session.edit("再編輯") { $0.rotate(1) }; c.didEdit(); #expect(c.checkpoint())
        #expect(try c.recovery.works().count == 1)
    }
    @Test(arguments:[840,1180]) func indexCardsAndControlsFitAtSupportedWidths(_ width: Int) async throws {
        _=NSApplication.shared
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("CaptoIndexLayout-"+UUID().uuidString)
        let c=AppController(); c.recovery=RecoveryStore(root:root); c.buildWindow()
        defer { c.showEditorPage(); c.window.delegate=nil; c.window.close(); try? FileManager.default.removeItem(at:root) }
        c.loadFixture(); let p=try #require(c.session.stored())
        for n in 0..<5 {
            var other=p; other.document.id=UUID(); other.document.name="測試工作 \(n)"
            try c.recovery.checkpoint(other)
        }
        c.window.setContentSize(NSSize(width:width,height:600))
        c.showRecoveryIndex(activateWindow:false)
        await c.recoveryThumbnailTask?.value
        let page=c.recoveryIndex
        c.window.contentView?.layoutSubtreeIfNeeded()
        func buttons(_ view: NSView) -> [NSButton] {
            view.subviews.flatMap { ($0 as? NSButton).map { [$0] } ?? buttons($0) }
        }
        let scroll=try #require(page.subviews.compactMap { $0 as? NSScrollView }.first)
        for card in try #require(scroll.documentView).subviews {
            #expect(card.frame.maxX <= scroll.contentView.bounds.width+1)
        }
        let visible=buttons(page).filter { !$0.isHiddenOrHasHiddenAncestor }
        for button in visible {
            let rect=button.convert(button.bounds,to:page)
            #expect(rect.minX >= 0 && rect.maxX <= page.bounds.width)
            #expect(rect.width >= button.intrinsicContentSize.width-1)
        }
        if let directory=ProcessInfo.processInfo.environment["CAPTO_PREVIEW_DIRECTORY"] {
            let bitmap=try #require(page.bitmapImageRepForCachingDisplay(in:page.bounds))
            page.cacheDisplay(in:page.bounds,to:bitmap)
            try #require(bitmap.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:directory).appendingPathComponent("recovery-\(width).png"))
        }
    }
    @Test func recoveryReplacementCancelPreservesEditorAndPreviousMetadata() throws {
        _=NSApplication.shared
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("CaptoIndex-"+UUID().uuidString)
        let c=AppController(); c.recovery=RecoveryStore(root:root); c.buildWindow()
        defer { c.recoveryTimer?.invalidate(); c.showEditorPage(); c.window.delegate=nil; c.window.close(); try? FileManager.default.removeItem(at:root) }
        c.loadFixture(); let original=try #require(c.session.document)
        #expect(c.checkpoint())
        try c.session.edit("旋轉") { $0.rotate(1) }; c.didEdit(); #expect(c.checkpoint())
        let edited=try #require(c.session.document)
        c.showRecoveryIndex(activateWindow:false)
        let item=try #require(c.recoveryIndex.items.first)
        #expect(item.canOpen && item.canOpenPrevious)
        c.replacementConfirmation={ _ in .alertFirstButtonReturn }
        c.openRecoveredWork(try #require(item.work.previous))
        #expect(c.session.document == edited && !c.recoveryIndex.isHidden)
        #expect(try ProjectStore().load(item.work.latest).document == edited)
        #expect(original.id == edited.id)
        let previous=try ProjectStore().load(#require(item.work.previous)).document
        c.replacementConfirmation={ _ in .alertSecondButtonReturn }
        c.openRecoveredWork(try #require(item.work.previous),activateWindow:false)
        #expect(c.session.document == previous && c.recoveryIndex.isHidden)
        #expect(c.session.isDirty && c.projectURL == nil)
    }
}
