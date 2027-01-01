import Foundation
import EditorCore

struct RecentAnnotationColors {
    private static let defaultsKey = "recentAnnotationColors"
    private static let capacity = 10
    private let defaults: UserDefaults
    private(set) var colors: [Color] = []

    init(defaults: UserDefaults) {
        self.defaults = defaults
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let saved = try? JSONDecoder().decode([Color].self, from: data) else { return }
        var seen = Set<UInt32>()
        for color in saved where color.isValidSwatch && seen.insert(color.swatchID).inserted {
            colors.append(color)
            if colors.count == Self.capacity { break }
        }
    }

    mutating func record(_ color: Color) {
        guard color.isValidSwatch else { return }
        let updated = [color] + colors.filter { $0.swatchID != color.swatchID }.prefix(Self.capacity - 1)
        guard updated != colors, let data = try? JSONEncoder().encode(updated) else { return }
        colors = updated
        defaults.set(data, forKey: Self.defaultsKey)
    }
}

extension Color {
    private var swatchComponents: [Double] { [r, g, b, a] }
    fileprivate var isValidSwatch: Bool { swatchComponents.allSatisfy { $0.isFinite && (0...1).contains($0) } }
    var swatchID: UInt32 {
        guard isValidSwatch else { return 0 }
        return swatchComponents.reduce(0) { ($0 << 8) | UInt32(($1 * 255).rounded()) }
    }
    var swatchHex: String { String(format: "#%06X", swatchID >> 8) }
    var swatchLabel: String { a == 1 ? swatchHex : "\(swatchHex) · 不透明度 \(Int((a * 100).rounded()))%" }
}
