import Foundation
import PlatformContracts

/// Local, unsandboxed Mac preference. A missing custom folder must never silently redirect a recording.
public struct RecordingDestination {
    public static let preferenceKey = "recordingDirectoryPath"
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public var customDirectory: URL? {
        defaults.string(forKey: Self.preferenceKey).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }
    public func directory() throws -> URL {
        if let path = defaults.string(forKey: Self.preferenceKey) {
            guard path.hasPrefix("/") else { throw ServiceError.unavailable(MacText.invalidFolder) }
            return try Self.validate(URL(fileURLWithPath: path, isDirectory: true))
        }
        return try Self.validate(FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
    }
    public func select(_ directory: URL) throws {
        let validated = try Self.validate(directory)
        defaults.set(validated.path, forKey: Self.preferenceKey)
    }
    public func reset() { defaults.removeObject(forKey: Self.preferenceKey) }
    @discardableResult public static func validate(_ directory: URL) throws -> URL {
        let url = directory.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard directory.isFileURL, FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
              FileManager.default.isWritableFile(atPath: url.path) else {
            throw ServiceError.unavailable(MacText.unwritableFolder)
        }
        return url
    }
    public static func outputURL(in directory: URL?, date: Date = Date()) throws -> URL {
        let root = try validate(directory ?? FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
        let stamp = DateFormatter(); stamp.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return root.appendingPathComponent("Capto_\(stamp.string(from: date))_\(UUID().uuidString).mp4")
    }
}
