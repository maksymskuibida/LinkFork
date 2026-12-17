// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LinkFork",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "LinkFork", targets: ["LinkFork"]),
        .executable(name: "L10nLint", targets: ["L10nLint"]),
    ],
    dependencies: [],
    targets: [
        .target(name: "PickerCore"),
        .executableTarget(name: "LinkFork", dependencies: ["PickerCore"]),
        .executableTarget(name: "L10nLint"),
        .testTarget(name: "PickerCoreTests", dependencies: ["PickerCore"]),
        .testTarget(name: "LinkForkTests", dependencies: ["LinkFork", "PickerCore"]),
        .testTarget(name: "L10nLintTests", dependencies: ["L10nLint"]),
    ],
    swiftLanguageModes: [.v5]
)
