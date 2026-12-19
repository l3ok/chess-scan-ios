// swift-tools-version:5.9
import PackageDescription

// The platform-independent core (rules, UCI, recognition, training logic). It builds and tests on macOS and Linux
// with `swift test`; the iOS app in ChessScan/ depends on it.
let package = Package(
    name: "ChessScanCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "ChessScanCore", targets: ["ChessScanCore"])],
    targets: [
        .target(name: "ChessScanCore", resources: [.copy("Resources")],
                // The recogniser and perft are far too slow unoptimised, so keep Debug builds of the core optimised too.
                swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .testTarget(name: "ChessScanCoreTests", dependencies: ["ChessScanCore"], resources: [.copy("Fixtures")]),
    ]
)
