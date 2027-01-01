import Foundation
import EditorCore
import PlatformContracts

public final class ProjectStore: DocumentStorage {
    private struct Manifest: Codable { var version: Int; var documentID: UUID; var asset: String }
    public init() {}
    private func read(_ url: URL, _ path: String, limit: Int) throws -> Data {
        let child=url.appendingPathComponent(path)
        let root=url.resolvingSymlinksInPath().standardizedFileURL.path+"/"
        guard child.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root),
              let n=try FileManager.default.attributesOfItem(atPath:child.path)[.size] as? NSNumber,
              n.intValue<=limit else { throw ServiceError.unavailable("專案資源路徑或大小無效。") }
        return try Data(contentsOf:child)
    }
    /// Index metadata without loading each full-resolution raster.
    public func document(at url: URL) throws -> Document {
        let m=try JSONDecoder().decode(Manifest.self,from:read(url,"manifest.json",limit:65536))
        guard (1...2).contains(m.version), m.asset == "assets/original.png" else { throw ServiceError.unavailable("不支援此專案版本或資源路徑。") }
        let doc=try JSONDecoder().decode(Document.self,from:read(url,"document.json",limit:32*1024*1024)); try doc.validated()
        guard (m.version == 2) == (doc.imageClip != nil) else { throw ServiceError.unavailable("專案版本與畫布資料不一致。") }
        guard doc.id == m.documentID else { throw ServiceError.unavailable("專案識別碼不一致。") }
        return doc
    }
    public func preview(at url: URL) throws -> Data { try read(url,"preview.png",limit:8*1024*1024) }
    public func load(_ url: URL) throws -> StoredProject {
        .init(document:try document(at:url),source:try read(url,"assets/original.png",limit:256*1024*1024))
    }
    public func save(_ project: StoredProject, preview: Data?, to url: URL) throws {
        try project.document.validated()
        let fm=FileManager.default, parent=url.deletingLastPathComponent()
        try fm.createDirectory(at:parent,withIntermediateDirectories:true)
        let stage=parent.appendingPathComponent(".capto-stage-"+UUID().uuidString)
        try fm.createDirectory(at:stage.appendingPathComponent("assets"),withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:stage) }
        let enc=JSONEncoder(); enc.outputFormatting=[.prettyPrinted,.sortedKeys]
        try enc.encode(Manifest(version:project.document.imageClip == nil ? 1 : 2,documentID:project.document.id,asset:"assets/original.png")).write(to:stage.appendingPathComponent("manifest.json"))
        try enc.encode(project.document).write(to:stage.appendingPathComponent("document.json"))
        try project.source.write(to:stage.appendingPathComponent("assets/original.png"))
        if let preview { try preview.write(to:stage.appendingPathComponent("preview.png")) }
        _ = try load(stage)
        if fm.fileExists(atPath:url.path) { _ = try fm.replaceItemAt(url,withItemAt:stage,backupItemName:nil,options:[]) }
        else { try fm.moveItem(at:stage,to:url) }
    }
}
/// Serial caller owns ordering. The limit counts documents, including both versions.
public final class RecoveryStore {
    public struct Work: Identifiable {
        public let id: UUID
        public let latest: URL
        public let previous: URL?
        public let modified: Date
    }
    public let root: URL
    public let maximumWorks: Int
    private let store=ProjectStore()
    public init(root: URL, maximumWorks: Int = 20) { self.root=root; self.maximumWorks=max(1,maximumWorks) }
    public func checkpoint(_ project: StoredProject, preview: Data? = nil) throws {
        let fm=FileManager.default; try fm.createDirectory(at:root,withIntermediateDirectories:true)
        let current=root.appendingPathComponent(project.document.id.uuidString+".capto")
        let previous=root.appendingPathComponent(project.document.id.uuidString+".previous.capto")
        if fm.fileExists(atPath:current.path), let valid=try? store.load(current) {
            try store.save(valid,preview:try? store.preview(at:current),to:previous)
        }
        // Prune only after the new checkpoint has successfully committed.
        try store.save(project,preview:preview,to:current)
        try enforceLimit(protecting:project.document.id)
    }
    public func entries() throws -> [URL] {
        let fm=FileManager.default
        guard fm.fileExists(atPath:root.path) else { return [] }
        return try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:[.contentModificationDateKey,.isDirectoryKey,.isSymbolicLinkKey]).filter {
            let values=try? $0.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
            return identity($0) != nil && values?.isDirectory == true && values?.isSymbolicLink != true
        }.sorted {
            let a=modified($0), b=modified($1)
            return a == b ? $0.lastPathComponent < $1.lastPathComponent : a > b
        }
    }
    public func works() throws -> [Work] {
        let groups=Dictionary(grouping:try entries(),by:{ identity($0)! })
        return groups.map { id,urls in
            let current=urls.first { !$0.lastPathComponent.contains(".previous.") }
            let previous=urls.first { $0.lastPathComponent.contains(".previous.") }
            return Work(id:id,latest:current ?? previous!,previous:current == nil ? nil : previous,
                        modified:urls.map { modified($0) }.max() ?? .distantPast)
        }.sorted { $0.modified == $1.modified ? $0.id.uuidString < $1.id.uuidString : $0.modified > $1.modified }
    }
    public func enforceLimit(protecting id: UUID? = nil) throws {
        let all=try works()
        let candidates=all.filter { $0.id != id }
        for work in candidates.suffix(max(0,all.count-maximumWorks)) { try remove(id:work.id) }
    }
    private func identity(_ url: URL) -> UUID? {
        guard url.pathExtension == "capto" else { return nil }
        let stem=url.deletingPathExtension().lastPathComponent
        return UUID(uuidString:stem.hasSuffix(".previous") ? String(stem.dropLast(9)) : stem)
    }
    private func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }
    public func remove(id: UUID) throws {
        // Resolve only enumerated owned entries: no arbitrary paths or symlink targets.
        for url in try entries() where identity(url) == id { try FileManager.default.removeItem(at:url) }
    }
}
