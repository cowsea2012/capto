import Foundation
import EditorCore
public struct ImageAsset: Sendable { public var data: Data; public var width: Int; public var height: Int; public var scale: Double; public var colorSpace: String
    public init(data: Data,width: Int,height: Int,scale: Double = 1,colorSpace: String = "sRGB") { self.data=data; self.width=width; self.height=height; self.scale=scale; self.colorSpace=colorSpace }
}
public enum CapturePermission: Sendable { case granted, notGranted }
public struct CaptureCapabilities: Sendable { public let modes: [CaptureMode]; public let supportsWindowShadows: Bool; public init(modes: [CaptureMode], supportsWindowShadows: Bool) { self.modes=modes; self.supportsWindowShadows=supportsWindowShadows } }
public enum CaptureMode: String, CaseIterable, Sendable { case region, display, window }
public struct CaptureRequest: Sendable { public var mode: CaptureMode; public var shadows: Bool; public init(_ mode: CaptureMode, shadows: Bool = true) { self.mode=mode; self.shadows=shadows } }
public enum ServiceError: Error, LocalizedError { case cancelled, permissionDenied, unavailable(String)
    public var errorDescription: String? { switch self { case .cancelled: return MacText.cancelled; case .permissionDenied: return MacText.permission; case .unavailable(let s): return s } }
}
public enum ImageFormat: String, Sendable { case png, jpeg }
@MainActor public protocol CaptureService { var capabilities: CaptureCapabilities { get }; var permission: CapturePermission { get }; func capture(_ request: CaptureRequest) async throws -> ImageAsset }
@MainActor public protocol ClipboardService { func readImage() throws -> ImageAsset; func writeImage(_ image: ImageAsset) throws }
@MainActor public protocol ImageRenderer { func render(_ document: Document, source: Data, format: ImageFormat) throws -> ImageAsset }
public struct StoredProject: Sendable { public var document: Document; public var source: Data; public init(document: Document, source: Data) { self.document=document; self.source=source } }
public protocol DocumentStorage { func load(_ url: URL) throws -> StoredProject; func save(_ project: StoredProject, preview: Data?, to url: URL) throws }
@MainActor public protocol HotkeyService { func register(key: UInt32, modifiers: UInt32, action: @escaping () -> Void) throws; func unregister() }
@MainActor public protocol AppRelaunchService { func scheduleRelaunch(bundleURL: URL, token: UUID) throws }
