import Foundation
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import Testing
import Tokenizers

private let qwen38MTPSidecar: URL = {
    let modelsDirectory = URL(
        filePath: ProcessInfo.processInfo.environment["LLM_MODELS_DIR"]
            ?? "/Volumes/EnvoyUltra/models"
    )
    return modelsDirectory.appending(path: "mlx-community/Qwen3.8-27B-MTP-4bit")
}()

private let qwen38MTPSidecarExists = FileManager.default.fileExists(
    atPath: qwen38MTPSidecar.path
)
private let runtimeTestsEnabled =
    ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1"

/// The upstream MTP factory must load the shipping mlx-community sidecar with
/// no local key-prefixing loader. The sidecar's safetensors keys are unprefixed
/// (`fc.*`, `layers.*`), and upstream's standalone checkpoint policy maps them
/// into the runtime `mtp.` namespace.
@Suite(.enabled(if: runtimeTestsEnabled && qwen38MTPSidecarExists))
struct Qwen38MTPFactoryLoadTests {
    @Test("factory loads the unprefixed mlx-community Qwen3.8 MTP sidecar")
    func factoryLoadsUnprefixedSidecar() async throws {
        await Qwen35TextMTPRegistration.register()

        let container = try await MTPDrafterModelFactory.shared.loadContainer(
            from: qwen38MTPSidecar,
            using: #huggingFaceTokenizerLoader()
        )
        let modelType = await container.perform { String(describing: type(of: $0.model)) }

        #expect(modelType.contains("Qwen35MTPDraftModel"))
    }
}
