import Foundation
import Testing
@testable import Capto

struct ImageExportFilenameTests {
    @Test func localDateAndTimeAcrossYearBoundary() {
        // 2026-12-31 16:05:09 UTC is already the next year in Macau.
        let date = ISO8601DateFormatter().date(from: "2026-12-31T16:05:09Z")!
        let macau = TimeZone(identifier: "Asia/Macau")!
        #expect(ImageExportFilename.make(format: .png, date: date, timeZone: macau) == "Capto_2027_01_01_00_05_09.png")
        #expect(ImageExportFilename.make(format: .jpeg, date: date, timeZone: macau) == "Capto_2027_01_01_00_05_09.jpg")
        #expect(ImageExportFilename.make(format: .png, date: date, timeZone: TimeZone(secondsFromGMT: 0)!) == "Capto_2026_12_31_16_05_09.png")
    }
}
