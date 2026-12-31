import Darwin
import Foundation
import LLMServerModels
import MLX
import MLXEmbedders
import MLXHuggingFace
@preconcurrency import MLXLMCommon
import Tokenizers

struct ModelQuantizationConfig: Decodable {
    struct Quantization: Decodable {
        let bits: Int?
    }

    let quantization: Quantization?
}

struct CachedModelListing {
    let path: String
    let mtime: Date?
    let models: [ModelInfo]
}

actor ModelConfigValidationCache {
    private var results: [String: Result<Void, MLXServiceError>] = [:]

    func validate(at path: String) throws {
        if let cached = results[path] {
            try cached.get()
            return
        }
        let configURL = URL(fileURLWithPath: path).appendingPathComponent("config.json")
        let result: Result<Void, MLXServiceError> = if
            let data = try? Data(contentsOf: configURL),
            let config = try? JSONDecoder.json5().decode(ModelQuantizationConfig.self, from: data),
            let bits = config.quantization?.bits,
            ![2, 3, 4, 5, 6, 8].contains(bits)
        {
            .failure(.unsupportedQuantization(bits))
        } else {
            .success(())
        }
        results[path] = result
        try result.get()
    }

    func clearAll() {
        results.removeAll()
    }
}

actor SpeculativeDiagnostics {
    private var resolution: SpeculativeDecodingResolution
    private var lastGenerationStats: GenerationRuntimeStats?

    init(profile: SpeculativeDecodingProfile) {
        resolution = .init(profile: profile, fallbackReason: "no speculative decoding request has run")
    }

    func update(_ resolution: SpeculativeDecodingResolution) {
        self.resolution = resolution
    }

    func current() -> SpeculativeDecodingResolution {
        resolution
    }

    func recordGenerationStats(_ stats: GenerationRuntimeStats) {
        lastGenerationStats = stats.withBlockSize(resolution.strategy?.blockSize)
    }

    func lastGenerationStatsSnapshot() -> GenerationRuntimeStats? {
        lastGenerationStats
    }
}

actor ActiveModelDiagnostics {
    private var modelID: String?

    func update(modelID: String) {
        self.modelID = modelID
    }

    func current() -> String? {
        modelID
    }

    func clear() {
        modelID = nil
    }
}

enum DistributedRuntimeProbe {
    private typealias ProbeFunction = @convention(c) (UnsafePointer<CChar>?) -> Bool

    static func backendAvailable(named backend: String?) -> Bool {
        guard let handle = dlopen(nil, RTLD_NOW) else { return false }
        defer { dlclose(handle) }
        guard let symbol = dlsym(handle, "mlx_distributed_is_available") else { return false }
        let function = unsafeBitCast(symbol, to: ProbeFunction.self)
        guard let backend else { return function(nil) }
        return backend.withCString { function($0) }
    }

    static func recommendation(for mode: DistributedInferenceMode, anyBackendAvailable: Bool) -> String {
        switch mode {
        case .off:
            "Distributed inference is disabled."
        case .auto, .replica:
            anyBackendAvailable
                ? "Host supports distributed backends; use diagnostics output to validate peers before enabling execution."
                : "Host lacks a ready distributed backend; keep execution local until the environment is prepared."
        case .pipelined:
            "Pipelined mode should be treated as experimental evaluation only until peer orchestration is added."
        case .wired:
            "Wired tensor-parallel mode remains upstream-limited; keep it in evaluation only."
        }
    }

    static func notes(mode: DistributedInferenceMode, jacclAvailable: Bool, anyBackendAvailable: Bool) -> [String] {
        var notes: [String] = []
        if mode != .off {
            notes.append("LLMServerPlus currently exposes distributed inference as diagnostics/evaluation only.")
            notes.append(
                "Request execution remains local until upstream vmlx distributed runtime support is production-ready."
            )
        }
        if !anyBackendAvailable {
            notes.append("No distributed MLX backend is currently available on this host.")
        }
        if mode == .wired {
            notes.append("vmlx wired/tensor-parallel execution is not fully implemented upstream.")
        }
        if mode == .pipelined {
            notes.append("vmlx TLS pipelined transport is currently limited and should be treated as experimental.")
        }
        if jacclAvailable {
            notes.append("JACCL capability probe passed on this host.")
        }
        return notes
    }
}

actor EmbeddingRuntime {
    private var containers: [String: EmbedderModelContainer] = [:]

    func embeddings(modelPath: String, texts: [String]) async throws -> ([[Float]], Int) {
        let container = try await container(for: modelPath)
        return await container.perform { context in
            MLXInferenceStream.withLock {
                let tokenizer = context.tokenizer
                let tokenized = texts.map { tokenizer.encode(text: $0, addSpecialTokens: true) }
                let maxLength = tokenized.reduce(1) { max($0, $1.count) }
                let eosTokenId = tokenizer.eosTokenId ?? 0
                let padded = MLX.stacked(tokenized.map { tokens in
                    MLXArray(tokens + Array(repeating: eosTokenId, count: maxLength - tokens.count))
                })
                let mask = (padded .!= eosTokenId)
                let tokenTypes = MLXArray.zeros(like: padded)
                let result = context.pooling(
                    context.model(padded, positionIds: nil, tokenTypeIds: tokenTypes, attentionMask: mask),
                    mask: mask,
                    normalize: true,
                    applyLayerNorm: true
                )
                result.eval()
                return (result.map { $0.asArray(Float.self) }, tokenized.reduce(0) { $0 + $1.count })
            }
        }
    }

    private func container(for modelPath: String) async throws -> EmbedderModelContainer {
        if let existing = containers[modelPath] { return existing }
        let loaded = try await EmbedderModelFactory.shared.loadContainer(
            from: URL(fileURLWithPath: modelPath),
            using: #huggingFaceTokenizerLoader()
        )
        containers[modelPath] = loaded
        return loaded
    }

    func clearAll() {
        containers.removeAll()
    }
}

public enum MLXServiceError: Error, Sendable, Equatable, CustomStringConvertible {
    case modelNotFound(String)
    case unsupportedQuantization(Int)
    case emptyEmbeddingInput
    case unsupportedEmbeddingEncodingFormat(String)

    public var isModelNotFound: Bool {
        if case .modelNotFound = self { return true }
        return false
    }

    public var description: String {
        switch self {
        case let .modelNotFound(name):
            "Model not found: \(name)"
        case let .unsupportedQuantization(bits):
            "Model uses \(bits)-bit quantization which is not supported by MLX (supported: 2, 3, 4, 5, 6, 8)"
        case .emptyEmbeddingInput:
            "Embedding input must contain at least one string."
        case let .unsupportedEmbeddingEncodingFormat(format):
            "Embedding encoding_format '\(format)' is not supported. Only 'float' is supported."
        }
    }
}
