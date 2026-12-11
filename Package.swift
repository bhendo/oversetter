// swift-tools-version: 6.2

// Builds the extension's pure Swift code, everything in
// Oversetter/Shared (Extension)/Core/, which must need nothing beyond Foundation, for
// two users outside Xcode: the unit tests (`swift test`, make test-swift), which run
// without Xcode, Safari or the Translation framework, and the batching bench
// (make bench), which runs it with a real translation session. The Xcode project
// compiles the same files straight into the extension targets.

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
        .executableTarget(
            name: "Bench",
            dependencies: ["OversetterCore"],
            path: "bench/swift"
        ),
    ],
    // The Xcode targets build with SWIFT_VERSION 5.0.
    swiftLanguageModes: [.v5]
)
