import Foundation
import EditorCore
import PlatformContracts
@MainActor public final class EditorSession {
    public private(set) var history: History?
    public private(set) var source: Data = Data()
    public private(set) var savedDocument: Document?
    public var document: Document? { history?.document }
    public var isDirty: Bool { document != savedDocument }
    public init() {}
    public func capture(_ request: CaptureRequest, using service: any CaptureService, name: String) async throws {
        let image=try await service.capture(request)
        try open(image,name:name)
    }
    public func open(_ image: ImageAsset, name: String) throws {
        let doc=Document(name:name,width:image.width,height:image.height); try doc.validated()
        history=History(doc); source=image.data; savedDocument=nil
    }
    public func open(_ project: StoredProject) throws { try project.document.validated(); history=History(project.document); source=project.source; savedDocument=project.document }
    public func edit(_ name: String, _ change: (inout Document) -> Void) throws {
        guard var doc=document else { return }; change(&doc); try doc.validated(); history?.commit(name,doc)
    }
    public func undo() { history?.undo() }; public func redo() { history?.redo() }
    public func clear() { history=nil; source=Data(); savedDocument=nil }
    public func markUnsaved() { savedDocument=nil }
    public func markSaved() { savedDocument=document }
    public func output(using renderer: any ImageRenderer, format: ImageFormat = .png) throws -> ImageAsset {
        guard let doc=document else { throw ServiceError.unavailable("請先開啟圖片或速拍。") }; return try renderer.render(doc,source:source,format:format)
    }
    public func stored() -> StoredProject? { document.map{StoredProject(document:$0,source:source)} }
}
