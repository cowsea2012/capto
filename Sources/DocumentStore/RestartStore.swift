import Foundation
import EditorCore
import PlatformContracts

public struct RestartState: Codable {
    public var documentID: UUID?
    public var projectURL: URL?
    public var isDirty: Bool
}

/// A restart snapshot is separate from both the user's saved project and recovery versions.
public final class RestartStore {
    public let root: URL
    private let store=ProjectStore()
    public init(root: URL) { self.root=root }
    private var updateMarker: URL { root.appendingPathComponent("pending-update.json") }

    /// The updater relaunches the app without custom command-line arguments.
    /// Keep its handoff pointer outside the replaceable application bundle.
    public func markPendingUpdate(_ token: UUID) throws {
        _ = try load(token)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        try JSONEncoder().encode(token).write(to:updateMarker,options:.atomic)
    }

    public func pendingUpdate() throws -> UUID? {
        guard FileManager.default.fileExists(atPath:updateMarker.path) else { return nil }
        return try JSONDecoder().decode(UUID.self,from:Data(contentsOf:updateMarker))
    }

    /// Never delete the snapshot here: a failed update remains recoverable.
    public func clearPendingUpdate(_ token: UUID) throws {
        guard try pendingUpdate() == token else { return }
        try FileManager.default.removeItem(at:updateMarker)
    }

    public func prepare(project: StoredProject?, projectURL: URL?, isDirty: Bool) throws -> UUID {
        let token=UUID(), directory=root.appendingPathComponent(token.uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        if let project { try store.save(project,preview:nil,to:directory.appendingPathComponent("project.capto")) }
        let state=RestartState(documentID:project?.document.id,projectURL:projectURL,isDirty:isDirty)
        try JSONEncoder().encode(state).write(to:directory.appendingPathComponent("state.json"),options:.atomic)
        _ = try load(token)
        return token
    }

    public func load(_ token: UUID) throws -> (state: RestartState, project: StoredProject?) {
        let directory=root.appendingPathComponent(token.uuidString)
        let state=try JSONDecoder().decode(RestartState.self,from:Data(contentsOf:directory.appendingPathComponent("state.json")))
        let project: StoredProject?
        if let id=state.documentID {
            let loaded=try store.load(directory.appendingPathComponent("project.capto"))
            guard loaded.document.id == id else { throw ServiceError.unavailable("重新啟動快照的文件識別碼不一致。") }
            project=loaded
        } else { project=nil }
        return (state,project)
    }

    /// Only remove the handoff copy after the receiving editor has restored it.
    public func finish(_ token: UUID) throws {
        try FileManager.default.removeItem(at:root.appendingPathComponent(token.uuidString))
    }
}
