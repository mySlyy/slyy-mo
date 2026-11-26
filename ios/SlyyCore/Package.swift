// swift-tools-version:6.0
import PackageDescription

// Protocol core of the Slyy iOS client: RACP models, pairing payload, the
// WebSocket JSON-RPC connection, event-stream bookkeeping and the transcript
// reducer. No UI, so it builds and tests with `swift test` on macOS and Linux.
let package = Package(
    name: "SlyyCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "SlyyCore", targets: ["SlyyCore"])],
    targets: [
        .target(name: "SlyyCore"),
        .testTarget(name: "SlyyCoreTests", dependencies: ["SlyyCore"]),
    ]
)
