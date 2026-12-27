// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AIPrivacyChecker",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PrivacyCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "aiprivacy", dependencies: ["PrivacyCore"]),
        .executableTarget(name: "AIPrivacyApp", dependencies: ["PrivacyCore"]),
        .testTarget(name: "PrivacyCoreTests", dependencies: ["PrivacyCore"]),
    ],
    swiftLanguageModes: [.v5]
)
