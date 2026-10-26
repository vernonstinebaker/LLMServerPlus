import Foundation
@testable import Inference
import MLX
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import MLXNN
import Testing
import Tokenizers

// Phase 54.1 spike: load Ternary-Bonsai-2-27B-mlx-2bit text-only through a
// manifest-driven rotated-quantized path and diff against the pack's bundled
// Python runtime fixtures (Scripts/prism-reference/generate_reference.py).
//
// Live-gated per repo convention (see MLXSpeculativeDecodingIntegrationTests):
//   LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS=1
//   LLMSERVERPLUS_TEST_PRISM_PACK_PATH=/Volumes/EnvoyUltra/models/prism-ml/Ternary-Bonsai-2-27B-mlx-2bit
//
// Spike scope: the manifest codec and rotated modules live here on purpose;
// steps 54.2+ promote them into Sources/ behind real unit tests.

private struct PackModule: Decodable {
    let path: String
    let block: Int
    let embedding: Bool
    let dtype: String
}

private enum SpikeFWHT {
    static func apply(_ x: MLXArray, block: Int, signs: MLXArray, inverse: Bool) -> MLXArray {
        var v = x.asType(.float32)
        if !inverse {
            v = signs * v
        }
        v = hadamardTransform(v.reshaped([-1, block]), scale: 1 / Float(block).squareRoot())
            .reshaped(v.shape)
        if inverse {
            v = signs * v
        }
        return v.asType(x.dtype)
    }
}

private final class SpikeRotatedLinear: Linear {
    let block: Int
    let signs: MLXArray
    let scales: MLXArray
    let biases: MLXArray?

    init(weight: MLXArray, scales: MLXArray, biases: MLXArray?, block: Int, signs: MLXArray) {
        self.block = block
        self.signs = signs
        self.scales = scales
        self.biases = biases
        super.init(weight: weight, bias: nil)
        freeze()
    }

    override var shape: (Int, Int) {
        let (out, packed) = weight.shape2
        return (out, packed * 32 / 2)
    }

    override func callAsFunction(_ x: MLXArray) -> MLXArray {
        let rotated = SpikeFWHT.apply(x, block: block, signs: signs, inverse: false)
        return quantizedMM(
            rotated, weight, scales: scales, biases: biases, transpose: true,
            groupSize: 128, bits: 2
        )
    }
}

private final class SpikeRotatedEmbedding: Embedding {
    let block: Int
    let signs: MLXArray
    let scales: MLXArray
    let biases: MLXArray?

    init(weight: MLXArray, scales: MLXArray, biases: MLXArray?, block: Int, signs: MLXArray) {
        self.block = block
        self.signs = signs
        self.scales = scales
        self.biases = biases
        super.init(weight: weight)
        freeze()
    }

    override var shape: (Int, Int) {
        let (rows, packed) = weight.shape2
        return (rows, packed * 32 / 2)
    }

    override func callAsFunction(_ x: MLXArray) -> MLXArray {
        let shape = x.shape
        let flat = x.reshaped([-1])
        let rows = dequantized(
            weight[flat], scales: scales[flat], biases: biases?[flat],
            groupSize: 128, bits: 2
        )
        let out = rows.reshaped(shape + [-1]).asType(.float16)
        return SpikeFWHT.apply(out, block: block, signs: signs, inverse: true)
    }
}

@Suite(.serialized)
struct PrismHadamardSpikeTests {
    private var runtimeTestsEnabled: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1"
    }

    private var packDirectory: URL? {
        let raw = ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_PRISM_PACK_PATH"]
            ?? "/Volumes/EnvoyUltra/models/prism-ml/Ternary-Bonsai-2-27B-mlx-2bit"
        var isDirectory: ObjCBool = false
        guard
            FileManager.default.fileExists(atPath: raw, isDirectory: &isDirectory),
            isDirectory.boolValue else { return nil }
        return URL(fileURLWithPath: raw)
    }

    private struct Fixture {
        let inputIDs: [Int32]
        let greedyTokens: [Int]
        let logits: [Float]
    }

    private func loadFixture(_ ref: URL, index: Int) throws -> Fixture {
        struct Meta: Decodable {
            let inputIDs: [Int]
            let greedyTokens: [Int]
            enum CodingKeys: String, CodingKey {
                case inputIDs = "input_ids"
                case greedyTokens = "greedy_tokens"
            }
        }
        let metaURL = ref.appendingPathComponent("p\(index).meta.json")
        let meta = try JSONDecoder().decode(Meta.self, from: Data(contentsOf: metaURL))
        let logitsData = try Data(contentsOf: ref.appendingPathComponent("p\(index).logits.f32"))
        let logits = logitsData.withUnsafeBytes { buffer in
            Array(buffer.bindMemory(to: Float.self))
        }
        return Fixture(
            inputIDs: meta.inputIDs.map(Int32.init),
            greedyTokens: meta.greedyTokens,
            logits: logits
        )
    }

    private func loadF32(_ url: URL) throws -> [Float] {
        let data = try Data(contentsOf: url)
        return data.withUnsafeBytes { buffer in Array(buffer.bindMemory(to: Float.self)) }
    }

    private func top1(_ values: [Float]) -> Int {
        var best = 0
        for index in 1 ..< values.count where values[index] > values[best] {
            best = index
        }
        return best
    }

    private func buildModel(pack: URL) throws -> Qwen35TextModel {
        let configObject = try JSONSerialization.jsonObject(
            with: Data(contentsOf: pack.appendingPathComponent("config.json"))
        ) as? [String: Any]
        guard
            let configObject,
            let textConfigJSON = configObject["text_config"],
            let modulesJSON = configObject["modules"] else
        {
            throw NSError(
                domain: "PrismSpike", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "config.json missing text_config/modules"]
            )
        }
        let textConfig = try JSONDecoder().decode(
            Qwen35TextConfiguration.self,
            from: JSONSerialization.data(withJSONObject: textConfigJSON)
        )
        let modules = try JSONDecoder().decode(
            [PackModule].self, from: JSONSerialization.data(withJSONObject: modulesJSON)
        )

        let (allWeights, _) = try loadArraysAndMetadata(
            url: pack.appendingPathComponent("model.safetensors")
        )

        // The pack stores tensors in the VLM namespace (`language_model.` prefix);
        // manifest paths are relative to the language model. Strip the prefix and
        // drop everything outside the text model (vision tower, VLM-only tensors).
        var weights: [String: MLXArray] = [:]
        for (key, value) in allWeights where key.hasPrefix("language_model.") {
            weights[String(key.dropFirst("language_model.".count))] = value
        }

        func spikeModule(_ record: PackModule) throws -> Module {
            let signsKey = record.path + ".signs"
            guard let signs = weights[signsKey] else {
                throw NSError(
                    domain: "PrismSpike", code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "missing tensor \(signsKey)"]
                )
            }
            guard
                let weight = weights[record.path + ".weight"],
                let scales = weights[record.path + ".scales"],
                let biases = weights[record.path + ".biases"] else
            {
                throw NSError(
                    domain: "PrismSpike", code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "missing packed tensors \(record.path)"]
                )
            }
            return record.embedding
                ? SpikeRotatedEmbedding(
                    weight: weight, scales: scales, biases: biases,
                    block: record.block, signs: signs
                )
                : SpikeRotatedLinear(
                    weight: weight, scales: scales, biases: biases,
                    block: record.block, signs: signs
                )
        }

        var updates: [(String, Module)] = []
        for record in modules {
            try updates.append((record.path, spikeModule(record)))
        }

        let model = Qwen35TextModel(textConfig)
        model.update(modules: ModuleChildren.unflattened(updates))

        // `.signs` tensors stay in the weight stream: the rotated modules expose
        // them as parameters (same mechanism as scales/biases), mirroring the
        // Python runtime's strict load.
        try model.update(parameters: ModuleParameters.unflattened(weights), verify: [.all])
        for (_, array) in model.parameters().flattened() {
            MLX.eval(array)
        }
        return model
    }

    @Test("fwht goldens match the Python reference", .timeLimit(.minutes(2)))
    func fwhtGoldensMatchReference() throws {
        guard runtimeTestsEnabled, let pack = packDirectory else {
            return
        }
        let ref = pack.appendingPathComponent(".ref", isDirectory: true)
        let entries = try JSONSerialization.jsonObject(
            with: Data(contentsOf: ref.appendingPathComponent("vectors.json"))
        ) as? [[String: Any]]
        let vectorCases = try #require(entries)
        for (index, entry) in vectorCases.enumerated() {
            let shape = entry["shape"] as? [Int] ?? []
            let block = entry["block"] as? Int ?? 0
            let input = try loadF32(ref.appendingPathComponent("v\(index).in.f32"))
            let signs = try loadF32(ref.appendingPathComponent("v\(index).signs.f32"))
            let expectedForward = try loadF32(ref.appendingPathComponent("v\(index).fwd.f32"))
            let expectedInverse = try loadF32(ref.appendingPathComponent("v\(index).inv.f32"))

            let x = MLXArray(input, [shape[0], shape[1]])
            let s = MLXArray(signs, [shape[1]])
            let forward = SpikeFWHT.apply(x, block: block, signs: s, inverse: false)
                .asType(.float32).asArray(Float.self)
            let inverse = SpikeFWHT.apply(x, block: block, signs: s, inverse: true)
                .asType(.float32).asArray(Float.self)

            let forwardDiff = zip(forward, expectedForward).map { abs($0 - $1) }.max() ?? 0
            let inverseDiff = zip(inverse, expectedInverse).map { abs($0 - $1) }.max() ?? 0
            print(
                "v\(index) block=\(block): forward maxDiff=\(forwardDiff) "
                    + "inverse maxDiff=\(inverseDiff)"
            )
            #expect(forwardDiff < 2e-4)
            #expect(inverseDiff < 2e-4)
        }
    }

    @Test("text forward matches the Python reference fixtures", .timeLimit(.minutes(15)))
    func textForwardMatchesReference() throws {
        guard runtimeTestsEnabled, let pack = packDirectory else {
            return
        }
        let ref = pack.appendingPathComponent(".ref", isDirectory: true)
        let model = try buildModel(pack: pack)

        for index in 0 ..< 3 {
            let fixture = try loadFixture(ref, index: index)
            let ids = MLXArray(fixture.inputIDs, [1, fixture.inputIDs.count])
            let cache = try model.newCache(parameters: nil)
            let logits = model(ids, cache: cache)
            MLX.eval(logits)

            let actual = logits[0, logits.shape[1] - 1].asType(.float32).asArray(Float.self)
            let maxDiff = zip(actual, fixture.logits).map { abs($0 - $1) }.max() ?? 0
            let top1Match = top1(actual) == top1(fixture.logits)

            var greedy = [Int(argMax(logits[0, logits.shape[1] - 1]).item(Int32.self))]
            var current = MLXArray([Int32(greedy[0])], [1, 1])
            for _ in 1 ..< fixture.greedyTokens.count {
                let out = model(current, cache: cache)
                let next = Int(argMax(out[0, out.shape[1] - 1]).item(Int32.self))
                greedy.append(next)
                current = MLXArray([Int32(next)], [1, 1])
            }
            let agreement = zip(greedy, fixture.greedyTokens).filter { $0 == $1 }.count

            print(
                "p\(index): logit maxDiff=\(maxDiff) top1Match=\(top1Match) "
                    + "greedy agreement=\(agreement)/\(fixture.greedyTokens.count)"
            )

            #expect(maxDiff < 0.25)
            #expect(top1Match)
            #expect(agreement >= fixture.greedyTokens.count * 3 / 4)
        }
    }

    @Test(
        "factory path: registered model reproduces the reference greedy stream",
        .timeLimit(.minutes(25))
    )
    func factoryPathMatchesReference() async throws {
        guard runtimeTestsEnabled, let pack = packDirectory else {
            return
        }
        let ref = pack.appendingPathComponent(".ref", isDirectory: true)
        await PrismHadamardModelRegistration.registerTextModel()
        let container = try await LLMModelFactory.shared.loadContainer(
            from: pack, using: #huggingFaceTokenizerLoader()
        )

        for index in 0 ..< 3 {
            let fixture = try loadFixture(ref, index: index)
            let tokens = try await container.perform { @Sendable context in
                let cache = try context.model.newCache(parameters: nil)
                let prompt = MLXArray(fixture.inputIDs, [1, fixture.inputIDs.count])
                let logits = context.model(prompt, cache: cache)
                var generated = [Int(argMax(logits[0, logits.shape[1] - 1]).item(Int32.self))]
                var current = MLXArray([Int32(generated[0])], [1, 1])
                for _ in 1 ..< fixture.greedyTokens.count {
                    let step = context.model(current, cache: cache)
                    let next = Int(argMax(step[0, step.shape[1] - 1]).item(Int32.self))
                    generated.append(next)
                    current = MLXArray([Int32(next)], [1, 1])
                }
                return generated
            }
            let agreement = zip(tokens, fixture.greedyTokens).filter { $0 == $1 }.count
            print(
                "p\(index): factory-path greedy agreement=\(agreement)/\(fixture.greedyTokens.count)"
            )
            #expect(agreement == fixture.greedyTokens.count)
        }
    }
}
