// swift-tools-version: 6.0
import PackageDescription

// Platform-neutral core of EgvoX Capture for iOS: configuration, session and API transport.
// No third-party dependencies. Builds and tests on macOS and Linux.
let package = Package(
    name: "CaptureCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "CaptureCore", targets: ["CaptureCore"])],
    targets: [
        .target(name: "CaptureCore"),
        .testTarget(name: "CaptureCoreTests", dependencies: ["CaptureCore"]),
    ]
)
