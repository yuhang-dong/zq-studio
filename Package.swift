// swift-tools-version: 6.3

import PackageDescription

let package = Package(
    name: "ZQStudio",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "ZQStudio", targets: ["ZQStudio"]),
        .executable(name: "zqstudio-mcp", targets: ["ZQMCP"]),
        .executable(name: "zqstudio-worker", targets: ["ZQWorker"])
    ],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "1.0.0"),
        .package(url: "https://github.com/Neywa-Labs/mlx-audio-swift.git", revision: "ea001a1087a813abd1d73d7267fb9f807bddb319"),
        .package(url: "https://github.com/ml-explore/mlx-swift.git", from: "0.33.0")
    ],
    targets: [
        .target(name: "ZQCore", resources: [.process("Resources")]),
        .target(name: "ZQSetup", dependencies: ["ZQCore"]),
        .target(name: "ZQTools", dependencies: [
            "ZQCore", .product(name: "MCP", package: "swift-sdk")
        ]),
        .executableTarget(name: "ZQStudio", dependencies: ["ZQCore", "ZQSetup"]),
        .executableTarget(name: "ZQMCP", dependencies: ["ZQTools", "ZQCore"]),
        .executableTarget(name: "ZQWorker", dependencies: [
            "ZQCore", .product(name: "MLXAudioTTS", package: "mlx-audio-swift"),
            .product(name: "MLXAudioCore", package: "mlx-audio-swift"),
            .product(name: "MLX", package: "mlx-swift")
        ]),
        .testTarget(name: "ZQTests", dependencies: ["ZQCore", "ZQTools", "ZQSetup"])
    ],
    swiftLanguageModes: [.v6]
)
