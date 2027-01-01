import Foundation
import PlatformContracts

enum ImageExportFilename {
    static func make(format: ImageFormat, date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy_MM_dd_HH_mm_ss"
        return "Capto_" + formatter.string(from: date) + (format == .png ? ".png" : ".jpg")
    }
}
