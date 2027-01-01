// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Capto", platforms: [.macOS(.v14)], products: [.executable(name: "Capto", targets: ["Capto"])], dependencies: [
    .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.0")
], targets: [
    .target(name: "EditorCore"),
    .target(name: "PlatformContracts", dependencies: ["EditorCore"]),
    .target(name: "Application", dependencies: ["EditorCore", "PlatformContracts"]),
    .target(name: "DocumentStore", dependencies: ["EditorCore", "PlatformContracts"]),
    .target(name: "MacPlatform", dependencies: ["EditorCore", "PlatformContracts"]),
    .executableTarget(name: "Capto", dependencies: ["EditorCore", "PlatformContracts", "Application", "DocumentStore", "MacPlatform", .product(name: "Sparkle", package: "Sparkle")], linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
    .testTarget(name: "CaptoTests", dependencies: ["EditorCore", "Application", "DocumentStore", "MacPlatform", "Capto"])
])
