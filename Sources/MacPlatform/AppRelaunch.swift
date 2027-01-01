import Foundation
import PlatformContracts

@MainActor public final class MacAppRelaunch: AppRelaunchService {
    public init() {}
    public func scheduleRelaunch(bundleURL: URL, token: UUID) throws {
        let script=bundleURL.appendingPathComponent("Contents/Resources/relaunch.sh")
        guard FileManager.default.isReadableFile(atPath:script.path) else {
            throw ServiceError.unavailable(MacText.relaunchMissing)
        }
        let helper=Process()
        helper.executableURL=URL(fileURLWithPath:"/bin/sh")
        // Arguments are passed directly, never interpolated into executable shell text.
        helper.arguments=[script.path,String(ProcessInfo.processInfo.processIdentifier),bundleURL.path,token.uuidString]
        helper.standardInput=FileHandle.nullDevice
        helper.standardOutput=FileHandle.nullDevice
        helper.standardError=FileHandle.nullDevice
        try helper.run()
    }
}
