import AppKit
import EditorCore
import PlatformContracts

/// Editable annotations contain no source image and are read only on explicit paste.
@MainActor public final class MacAnnotationClipboard {
    public static let type = NSPasteboard.PasteboardType("app.capto.annotation")
    private struct Payload: Codable { let version: Int; let annotation: Annotation }
    private let pasteboard: NSPasteboard
    public init(pasteboard: NSPasteboard = .general) { self.pasteboard=pasteboard }
    public var changeCount: Int { pasteboard.changeCount }

    private func validate(_ annotation: Annotation) throws {
        guard Tool.available.contains(annotation.tool) else { throw ModelError.invalidDocument }
        var document=Document(name:MacText.clipboardAnnotation,width:1,height:1)
        document.objects=[annotation]
        try document.validated()
    }
    public func write(_ annotation: Annotation) throws {
        try validate(annotation)
        let data=try JSONEncoder().encode(Payload(version:1,annotation:annotation))
        guard data.count <= 16*1024*1024 else { throw ModelError.invalidDocument }
        let item=NSPasteboardItem()
        guard item.setData(data,forType:Self.type) else { throw ServiceError.unavailable(MacText.copyAnnotation) }
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else { throw ServiceError.unavailable(MacText.clipboardWrite) }
    }
    public func read() throws -> Annotation? {
        guard let data=pasteboard.data(forType:Self.type) else { return nil }
        guard data.count <= 16*1024*1024 else { throw ModelError.invalidDocument }
        let payload=try JSONDecoder().decode(Payload.self,from:data)
        guard payload.version == 1 else { throw ModelError.invalidDocument }
        try validate(payload.annotation)
        return payload.annotation
    }
}
