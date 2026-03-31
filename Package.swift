// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LLMServerPlus",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "llmserverplus", targets: ["LLMServerPlus"]),
        .executable(name: "LLMServerPlusUI", targets: ["LLMServerPlusUI"]),
        .library(name: "LLMServerUI", targets: ["LLMServerUI"]),
        .library(name: "LLMServerCLI", targets: ["LLMServerCLI"]),
        .library(name: "LLMServerModels", targets: ["LLMServerModels"]),
        .library(name: "Inference", targets: ["Inference"]),
        .library(name: "Providers", targets: ["Providers"]),
        .library(name: "ServerCore", targets: ["ServerCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-log.git", from: "1.5.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.88.0"),
        .package(url: "https://github.com/apple/swift-system.git", from: "1.6.0"),
        .package(url: "https://github.com/ml-explore/mlx-swift", from: "0.29.1"),
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", branch: "main"),
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk", branch: "main"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.1.6"),
        .package(url: "https://github.com/orlandos-nl/IkigaJSON", from: "2.3.2"),
    ],
    targets: [
        .target(
            name: "LLMServerModels",
            dependencies: [
                .product(name: "IkigaJSON", package: "IkigaJSON"),
            ],
            path: "Sources/LLMServerModels"
        ),
        .target(
            name: "Inference",
            dependencies: [
                "LLMServerModels",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "MCP", package: "swift-sdk"),
                .product(name: "SystemPackage", package: "swift-system"),
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXVLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "Hub", package: "swift-transformers"),
                .product(name: "IkigaJSON", package: "IkigaJSON"),
            ],
            path: "Sources/Inference"
        ),
        .target(
            name: "Providers",
            dependencies: [
                "LLMServerModels",
                .product(name: "IkigaJSON", package: "IkigaJSON"),
            ],
            path: "Sources/Providers"
        ),
        .target(
            name: "LLMServerCLI",
            dependencies: ["LLMServerModels"],
            path: "Sources/LLMServerCLI"
        ),
        .target(
            name: "LLMServerUI",
            dependencies: [
                "LLMServerCLI",
                "LLMServerModels",
                "Providers",
            ],
            path: "Sources/LLMServerUI"
        ),
        .target(
            name: "ServerCore",
            dependencies: [
                "LLMServerModels",
                "Inference",
                "Providers",
                .product(name: "MCP", package: "swift-sdk"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "IkigaJSON", package: "IkigaJSON"),
            ],
            path: "Sources/ServerCore"
        ),
        .executableTarget(
            name: "LLMServerPlus",
            dependencies: [
                "LLMServerCLI",
                "LLMServerModels",
                "Inference",
                "Providers",
                "ServerCore",
            ],
            path: "Sources/LLMServerPlus"
        ),
        .executableTarget(
            name: "LLMServerPlusUI",
            dependencies: [
                "LLMServerUI",
                "LLMServerCLI",
                "LLMServerModels",
                "Providers",
            ],
            path: "Sources/LLMServerPlusUI"
        ),
        .testTarget(
            name: "ModelTests",
            dependencies: ["LLMServerModels"],
            path: "Tests/ModelTests"
        ),
        .testTarget(
            name: "InferenceTests",
            dependencies: ["Inference", "LLMServerModels"],
            path: "Tests/InferenceTests"
        ),
        .testTarget(
            name: "ServerCoreTests",
            dependencies: [
                "ServerCore",
                "LLMServerModels",
                "Inference",
                "Providers",
                .product(name: "MCP", package: "swift-sdk"),
                .product(name: "NIOEmbedded", package: "swift-nio"),
            ],
            path: "Tests/ServerCoreTests"
        ),
        .testTarget(
            name: "ProviderTests",
            dependencies: ["Providers", "LLMServerModels"],
            path: "Tests/ProviderTests"
        ),
        .testTarget(
            name: "UITests",
            dependencies: [
                "LLMServerUI",
                "LLMServerCLI",
                "LLMServerModels",
                "Providers",
            ],
            path: "Tests/UITests"
        ),
        .testTarget(
            name: "IntegrationTests",
            dependencies: [
                "LLMServerCLI",
                "LLMServerUI",
                "ServerCore",
                "LLMServerModels",
                "Inference",
                "Providers",
                .product(name: "MCP", package: "swift-sdk"),
                .product(name: "NIOEmbedded", package: "swift-nio"),
            ],
            path: "Tests/IntegrationTests"
        ),
    ]
)
