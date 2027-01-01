import Testing
import Foundation
@testable import MacPlatform

struct RecordingDestinationTests {
    private func suite() throws -> (UserDefaults, String) {
        let name = "Capto.RecordingDestinationTests.\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }
    @Test func defaultCustomReloadAndReset() throws {
        let (defaults, name) = try suite(); defer { defaults.removePersistentDomain(forName: name) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let preference = RecordingDestination(defaults: defaults)
        let downloads = try preference.directory()
        #expect(preference.customDirectory == nil)
        #expect(downloads.standardizedFileURL == FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].standardizedFileURL)
        try preference.select(root)
        let reloaded = RecordingDestination(defaults: try #require(UserDefaults(suiteName: name)))
        #expect(try reloaded.directory() == root.standardizedFileURL)
        let first = try RecordingDestination.outputURL(in: reloaded.directory())
        let second = try RecordingDestination.outputURL(in: reloaded.directory())
        #expect(first.deletingLastPathComponent() == root.standardizedFileURL)
        #expect(first.pathExtension == "mp4"); #expect(first != second)
        #expect(!FileManager.default.fileExists(atPath: first.path))
        preference.reset(); #expect(try preference.directory() == downloads)
    }
    @Test func invalidSelectionPreservesPreviousAndMissingFolderDoesNotFallback() throws {
        let (defaults, name) = try suite(); defer { defaults.removePersistentDomain(forName: name) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let preference = RecordingDestination(defaults: defaults); try preference.select(root)
        let file = root.appendingPathComponent("file.txt"); try Data([1]).write(to: file)
        #expect(throws: (any Error).self) { try preference.select(file) }
        #expect(try preference.directory() == root.standardizedFileURL)
        #expect(throws: (any Error).self) { try preference.select(URL(string: "https://example.com/folder")!) }
        try FileManager.default.removeItem(at: root)
        #expect(throws: (any Error).self) { try preference.directory() }
        #expect(throws: (any Error).self) { try RecordingDestination.outputURL(in: root) }
        #expect(preference.customDirectory == root)
    }
    @Test func malformedStoredPathRequiresSelection() throws {
        let (defaults, name) = try suite(); defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("relative-folder", forKey: RecordingDestination.preferenceKey)
        #expect(throws: (any Error).self) { try RecordingDestination(defaults: defaults).directory() }
    }
}
