// swift-tools-version: 6.2

// Unit tests for the extension's pure Swift code: everything in
// Oversetter/Shared (Extension)/Core/, which must need nothing beyond Foundation. The
// Xcode project compiles the same files straight into the extension targets; this
// package exists only so `swift test` (make test-swift) can run them without Xcode,
// Safari or the Translation framework.

import PackageDescription

let package = Package(
    name: "Oversetter",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "OversetterCore", path: "Oversetter/Shared (Extension)/Core"),
        .testTarget(
            name: "OversetterCoreTests",
            dependencies: ["OversetterCore"],
            path: "tests/swift"
        ),
    ],
    // The Xcode targets build with SWIFT_VERSION 5.0.
    swiftLanguageModes: [.v5]
)
