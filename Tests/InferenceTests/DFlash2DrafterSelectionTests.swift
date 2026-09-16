import Foundation
import MLXLMCommon
import Testing

@Suite("DFlash2 drafter selection")
struct DFlash2DrafterSelectionTests {
    private func writeDrafterFolder(
        directory: URL,
        dflashConfig: [String: Any]? = [
            "block_size": 8,
            "conv_kernel_size": 2,
            "selector_rank": 256,
            "selector_top_k": 16,
            "target_layer_ids": [5, 19, 33, 47, 61]
        ],
        vocabSize: Int = 248_320,
        hiddenSize: Int = 5120,
        numTargetLayers: Int? = nil,
        weightFileCount: Int = 2
    ) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var root: [String: Any] = [
            "vocab_size": vocabSize,
            "hidden_size": hiddenSize
        ]
        if let dflashConfig {
            root["dflash_config"] = dflashConfig
        }
        if let numTargetLayers {
            root["num_target_layers"] = numTargetLayers
        }
        let configData = try JSONSerialization.data(
            withJSONObject: root, options: [.sortedKeys]
        )
        try configData.write(to: directory.appendingPathComponent("config.json"))
        for index in 0 ..< weightFileCount {
            let url = directory.appendingPathComponent("model-\(index).safetensors")
            try Data(repeating: 0, count: 1024).write(to: url)
        }
        return directory
    }

    private func targetConfig(
        vocabSize: Int = 248_320,
        hiddenSize: Int = 5120,
        numHiddenLayers: Int = 62
    ) throws -> Data {
        let root: [String: Any] = [
            "text_config": [
                "vocab_size": vocabSize,
                "hidden_size": hiddenSize,
                "num_hidden_layers": numHiddenLayers
            ]
        ]
        return try JSONSerialization.data(withJSONObject: root)
    }

    @Test("read parses a well-formed drafter folder")
    func readsWellFormedDrafter() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dflash2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try writeDrafterFolder(directory: directory)

        let info = try #require(VMLXDFlash2DrafterInfo.read(at: directory))
        #expect(info.blockSize == 8)
        #expect(info.vocabularySize == 248_320)
        #expect(info.targetLayerIDs == [5, 19, 33, 47, 61])
        #expect(info.targetLayerCount == 62)
        #expect(info.weightBytes == 2048)
        #expect(info.summary.contains("block 8"))
    }

    @Test("read returns nil for a folder without dflash_config")
    func rejectsNonDFlashFolder() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dflash2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try writeDrafterFolder(directory: directory, dflashConfig: nil)

        #expect(VMLXDFlash2DrafterInfo.read(at: directory) == nil)
    }

    @Test("read returns nil for a DFlash 1 checkpoint lacking selector and conv")
    func rejectsDFlash1Checkpoint() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dflash2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try writeDrafterFolder(
            directory: directory,
            dflashConfig: ["block_size": 4, "target_layer_ids": [5, 19, 33, 47, 61]]
        )

        #expect(VMLXDFlash2DrafterInfo.read(at: directory) == nil)
    }

    @Test("mismatchReason flags vocabulary, depth, and hidden-size mismatches")
    func mismatchReasons() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dflash2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try writeDrafterFolder(directory: directory)
        let info = try #require(VMLXDFlash2DrafterInfo.read(at: directory))

        let vocabulary = try info.mismatchReason(configData: targetConfig(vocabSize: 151_936))
        #expect(vocabulary?.contains("vocabulary") == true)

        let depth = try info.mismatchReason(configData: targetConfig(numHiddenLayers: 36))
        #expect(depth?.contains("layer 61") == true)

        let hidden = try info.mismatchReason(configData: targetConfig(hiddenSize: 4096))
        #expect(hidden?.contains("hidden size") == true)

        #expect(try info.mismatchReason(configData: targetConfig()) == nil)
    }

    @Test("mismatchReason tolerates missing target config")
    func mismatchReasonWithoutConfig() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dflash2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try writeDrafterFolder(directory: directory)
        let info = try #require(VMLXDFlash2DrafterInfo.read(at: directory))

        #expect(info.mismatchReason(configData: nil) == nil)
    }
}
