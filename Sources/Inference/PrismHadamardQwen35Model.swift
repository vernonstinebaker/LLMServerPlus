import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXNN

/// `prism_hadamard_qwen35` text model: a Qwen3.5 text backbone whose packed
/// ternary weights are stored in a Hadamard-rotated basis. Composition, not
/// subclassing: the wrapped `Qwen35TextModel` is the only child module under
/// the `inner` key, and `sanitize` rewrites the checkpoint's
/// `language_model.` namespace onto that tree while swapping the manifest's
/// modules for rotated ones.
///
/// The fused GDN input projection must stay disabled: it would replace the
/// rotated projections with shared views and silently drop the activation
/// transform, so `prepare()` keeps the protocol's no-op default.
public final class PrismHadamardQwen35TextModel: Module, LLMModel {
    @ModuleInfo(key: PrismHadamardWeightNamespace.wrapperModuleKey)
    private var inner: Qwen35TextModel

    public let manifest: PrismHadamardManifest

    public init(configData: Data) throws {
        let manifest = try PrismHadamardManifest(configData: configData)
        let textConfig = try JSONDecoder().decode(
            Qwen35TextConfiguration.self, from: manifest.textConfigJSON
        )
        self.manifest = manifest
        super.init()
        inner = Qwen35TextModel(textConfig)
    }

    public var vocabularySize: Int {
        inner.vocabularySize
    }

    public var kvHeads: [Int] {
        inner.kvHeads
    }

    public var toolCallFormat: ToolCallFormat? {
        inner.toolCallFormat
    }

    public var reasoningConfig: ReasoningConfig? {
        inner.reasoningConfig
    }

    public var loraLayers: [Module] {
        inner.loraLayers
    }

    public var loraDefaultKeys: [String] {
        inner.loraDefaultKeys
    }

    /// The loader path cannot throw here, so contract violations abort instead
    /// of loading a model that would silently produce wrong output.
    ///
    /// `inner.sanitize` is deliberately bypassed: its conv-norm shifting is for
    /// checkpoints saved in the unshifted convention, while the Prism pack
    /// carries the runtime convention the Python reference loads as-is
    /// (verified by the 54.1 cross-runtime spike).
    public func sanitize(weights: [String: MLXArray]) -> [String: MLXArray] {
        guard
            let stripped = try? PrismHadamardWeightNamespace.stripCheckpointNamespace(weights) else
        {
            fatalError("Prism Hadamard load refused: no \(PrismHadamardManifest.checkpointNamespace)* text tensors")
        }
        do {
            try PrismHadamardInstaller.installRotatedModules(
                into: inner, weights: stripped, manifest: manifest
            )
        } catch {
            fatalError("Prism Hadamard load refused: \(error)")
        }
        return PrismHadamardWeightNamespace.applyWrapperPrefix(stripped)
    }

    public func prepare() throws {}

    public func callAsFunction(_ input: LMInput.Text, cache: [KVCache]?, state: LMOutput.State?)
        -> LMOutput
    {
        inner.callAsFunction(input, cache: cache, state: state)
    }

    public func callAsFunction(_ inputs: MLXArray, cache: [KVCache]?) -> MLXArray {
        inner.callAsFunction(inputs, cache: cache)
    }

    public func newCache(parameters: GenerateParameters?) throws -> [KVCache] {
        try inner.newCache(parameters: parameters)
    }
}
