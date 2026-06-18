// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LLMServerPlus",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "llmserverplus", targets: ["LLMServerPlus"]),
        .executable(name: "LLMServerPlusUI", targets: ["LLMServerPlusUI"]),
        .library(name: "LLMServerUI", targets: ["LLMServerUI"]),
        .library(name: "LLMServerCLI", targets: ["LLMServerCLI"]),
        .library(name: "LLMServerModels", targets: ["LLMServerModels"]),
        .library(name: "Inference", targets: ["Inference"]),
        .library(name: "Providers", targets: ["Providers"]),
        .library(name: "ServerCore", targets: ["ServerCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.98.0"),
        .package(
            url: "https://github.com/osaurus-ai/mlx-swift",
            revision: "0a56f9041d56b4b8161f67a6cbd540ae66efc9fd"
        ),
        .package(
            url: "https://github.com/osaurus-ai/vmlx-swift-lm",
            revision: "4546a5d720e7013adffdbddd728c6106e4f9e637"
        ),
        .package(url: "https://github.com/huggingface/swift-huggingface", from: "0.9.0"),
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk", from: "0.12.0"),
        .package(
            url: "https://github.com/osaurus-ai/swift-transformers",
            revision: "94a85cb126d7250333ae18a5c0d6f50f36d7093a"
        ),
        .package(url: "https://github.com/osaurus-ai/Jinja.git", from: "2.3.5"),
        .package(url: "https://github.com/SimplyDanny/SwiftLintPlugins", from: "0.63.2"),
        .package(url: "https://github.com/nicklockwood/SwiftFormat", from: "0.61.0")
    ],
    targets: [
        .target(
            name: "LLMServerModels",
            dependencies: [],
            path: "Sources/LLMServerModels",
            plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")]
        ),
        .target(
            name: "Inference",
            dependencies: [
                "LLMServerModels",
                .product(name: "MCP", package: "swift-sdk"),
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXLLM", package: "vmlx-swift-lm"),
                .product(name: "MLXVLM", package: "vmlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "vmlx-swift-lm"),
                .product(name: "MLXEmbedders", package: "vmlx-swift-lm"),
                .product(name: "MLXHuggingFace", package: "vmlx-swift-lm"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
                .product(name: "Tokenizers", package: "swift-transformers"),
                .product(name: "Jinja", package: "jinja")
            ],
            path: "Sources/Inference",
            plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")]
        ),
        .target(
            name: "Providers",
            dependencies: [
                "LLMServerModels"
            ],
            path: "Sources/Providers",
            plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")]
        ),
        .target(
            name: "LLMServerCLI",
            dependencies: ["LLMServerModels"],
            path: "Sources/LLMServerCLI",
            plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")]
        ),
        .target(
            name: "LLMServerUI",
            dependencies: [
                "LLMServerCLI",
                "LLMServerModels"
            ],
            path: "Sources/LLMServerUI",
            plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")]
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
                .product(name: "NIOPosix", package: "swift-nio")
            ],
            path: "Sources/ServerCore",
            plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")]
        ),
        .executableTarget(
            name: "LLMServerPlus",
            dependencies: [
                "LLMServerCLI",
                "LLMServerModels",
                "Inference",
                "Providers",
                "ServerCore"
            ],
            path: "Sources/LLMServerPlus",
            plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")]
        ),
        .executableTarget(
            name: "LLMServerPlusUI",
            dependencies: [
                "LLMServerUI",
                "LLMServerCLI",
                "LLMServerModels"
            ],
            path: "Sources/LLMServerPlusUI",
            plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")]
        ),
        .testTarget(
            name: "ModelTests",
            dependencies: ["LLMServerModels"],
            path: "Tests/ModelTests"
        ),
        .testTarget(
            name: "InferenceTests",
            dependencies: [
                "Inference",
                "LLMServerModels",
                .product(name: "MLXLMCommon", package: "vmlx-swift-lm"),
                .product(name: "MLXEmbedders", package: "vmlx-swift-lm")
            ],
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
                .product(name: "NIOEmbedded", package: "swift-nio")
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
                "Providers"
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
                .product(name: "NIOEmbedded", package: "swift-nio")
            ],
            path: "Tests/IntegrationTests"
        )
    ]
)
