import Foundation

/// A display-local rectangle in top-left point coordinates. Independent of image documents.
public struct RecordingRegion: Sendable {
    public let displayID: UInt32
    public let rect: CGRect
    public init(displayID: UInt32, rect: CGRect) { self.displayID=displayID; self.rect=rect }
}
public struct ScreenRecordingOptions: Sendable {
    public var systemAudio: Bool
    public var outputDirectory: URL?
    public init(systemAudio: Bool = false, outputDirectory: URL? = nil) { self.systemAudio=systemAudio; self.outputDirectory=outputDirectory }
}
@MainActor public protocol ScreenRecordingService: AnyObject {
    var onFailure: ((Error) -> Void)? { get set }
    func start(region: RecordingRegion, options: ScreenRecordingOptions) async throws
    func stop() async throws -> URL
}
