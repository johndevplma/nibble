// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Nibble",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Nibble", targets: ["Nibble"]),
    ],
    targets: [
        // Foundation-only: Markdown line/inline model, edit commands, note store.
        .target(name: "NibbleCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        // AppKit: shared styling engine + text view used by editor and popover.
        .target(name: "NibbleEditor", dependencies: ["NibbleCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Nibble", dependencies: ["NibbleCore", "NibbleEditor"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "NibbleCoreTests", dependencies: ["NibbleCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "NibbleEditorTests", dependencies: ["NibbleEditor", "NibbleCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
