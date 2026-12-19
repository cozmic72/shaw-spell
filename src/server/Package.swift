// swift-tools-version: 5.9
import PackageDescription

let warningsAsErrors: [SwiftSetting] = [.unsafeFlags(["-warnings-as-errors"])]

let package = Package(
    name: "Shaw-Spell",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(path: "../../external/shaw-spell-engine")
    ],
    targets: [
        .executableTarget(
            name: "Shaw-Spell",
            dependencies: [.product(name: "SpellingCorrectionKit", package: "shaw-spell-engine")],
            path: "Sources",
            swiftSettings: warningsAsErrors
        ),
        .testTarget(
            name: "Shaw-SpellTests",
            dependencies: ["Shaw-Spell"],
            path: "Tests",
            swiftSettings: warningsAsErrors
        ),
    ]
)
