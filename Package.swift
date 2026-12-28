// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "mic-bridge",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "MicBridgeCore"),
        .target(name: "MicBridgeDriver", linkerSettings: [.linkedFramework("CoreAudio")]),
        .executableTarget(name: "micbridge", dependencies: ["MicBridgeCore", "MicBridgeDriver"]),
        .executableTarget(name: "MicBridgeApp", dependencies: ["MicBridgeCore"]),
        .testTarget(name: "MicBridgeCoreTests", dependencies: ["MicBridgeCore"]),
        .testTarget(name: "MicBridgeDriverTests", dependencies: ["MicBridgeDriver"]),
    ]
)
