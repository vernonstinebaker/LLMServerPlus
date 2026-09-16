import Foundation
import Inference
import Testing

struct StandaloneMTPDrafterLoaderTests {
    @Test("unprefixed sidecar keys are nested under mtp")
    func prefixesUnprefixedSidecarKeys() {
        let keys = ["norm.weight", "fc.weight", "layers.0.mlp.up_proj.weight"]
        #expect(
            StandaloneMTPDrafterLoader.prefixedKeys(keys)
                == ["mtp.norm.weight", "mtp.fc.weight", "mtp.layers.0.mlp.up_proj.weight"]
        )
    }

    @Test("in-checkpoint mtp keys are left unchanged")
    func leavesPrefixedKeysUnchanged() {
        let keys = ["mtp.norm.weight", "mtp.fc.weight"]
        #expect(StandaloneMTPDrafterLoader.prefixedKeys(keys) == keys)
    }

    @Test("mlx-community Qwen3.8 MTP sidecar keys are unprefixed")
    func qwen38MTPSidecarKeysNeedPrefixing() throws {
        let sidecar = URL(filePath: Self.modelsPath)
            .appending(path: "mlx-community/Qwen3.8-27B-MTP-4bit/model.safetensors")
        guard FileManager.default.fileExists(atPath: sidecar.path) else { return }

        let keys = try safetensorKeys(at: sidecar)
        #expect(!keys.isEmpty)
        #expect(!keys.contains(where: { $0 == "mtp" || $0.hasPrefix("mtp.") }))

        let keptByFactorySanitize = keys.filter { $0.hasPrefix("mtp.") }
        #expect(keptByFactorySanitize.isEmpty)

        let prefixed = StandaloneMTPDrafterLoader.prefixedKeys(keys)
        #expect(prefixed.count == keys.count)
        #expect(prefixed.allSatisfy { $0.hasPrefix("mtp.") })
    }
}

extension StandaloneMTPDrafterLoaderTests {
    private static var modelsPath: String {
        ProcessInfo.processInfo.environment["LLM_MODELS_DIR"]
            ?? "/Volumes/EnvoyUltra/models"
    }

    private func safetensorKeys(at url: URL) throws -> [String] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let sizeBytes = try handle.read(upToCount: 8), sizeBytes.count == 8 else {
            throw NSError(domain: "SafetensorsHeader", code: 1)
        }
        let headerSize = sizeBytes.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
        guard let headerBytes = try handle.read(upToCount: Int(headerSize)) else {
            throw NSError(domain: "SafetensorsHeader", code: 2)
        }
        let header = try JSONSerialization.jsonObject(with: headerBytes) as? [String: Any] ?? [:]
        return header.keys.filter { $0 != "__metadata__" }.sorted()
    }
}
