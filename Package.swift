// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Jot",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Jot", targets: ["Jot"]),
    ],
    targets: [
        // Foundation-only: Markdown line/inline model, edit commands, note store.
        .target(name: "JotCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        // AppKit: shared styling engine + text view used by editor and popover.
        .target(name: "JotEditor", dependencies: ["JotCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Jot", dependencies: ["JotCore", "JotEditor"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "JotCoreTests", dependencies: ["JotCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "JotEditorTests", dependencies: ["JotEditor", "JotCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
