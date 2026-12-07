import Foundation
import LLMServerModels
import Testing

struct AgentServingPresetTests {
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private var exampleConfigURL: URL {
        repoRoot.appendingPathComponent("config/agent-serving.example.json")
    }

    @Test("agent-serving example config decodes into ServerConfig")
    func exampleConfigDecodes() throws {
        let data = try Data(contentsOf: exampleConfigURL)
        let config = try JSONCoding.decode(ServerConfig.self, from: data)

        #expect(config.runtimeProfile == .agent)
        #expect(config.speculativeDecodingProfile == .mtp)
        #expect(config.localWiredLimitMB == 32768)
        #expect(config.maxConcurrentInferenceSlots == 1)
        #expect(config.maxPrefixCachesPerModel == 2)
        #expect(config.maxPrefixKeyTokens == 512)
        #expect(config.enableDiskCache == false)
        #expect(config.speculativeBlockSize == 4)
        #expect(config.draftModelPaths["mlx-community/Qwen3.8-27B-4bit"]
            == "mlx-community/Qwen3.8-27B-MTP-4bit")
    }

    @Test("agent runtime profile applies expected KV overrides")
    func agentProfileOverrides() {
        #expect(RuntimeProfile.agent.overrides.kvBits == 8)
        #expect(RuntimeProfile.agent.overrides.maxKV == 8192)
        #expect(RuntimeProfile.agent.overrides.prefillStep == 1024)
    }

    @Test("agent-serving documentation references exist")
    func documentationReferencesExist() {
        #expect(FileManager.default.fileExists(
            atPath: repoRoot
                .appendingPathComponent("docs/agent-serving.md").path
        ))
        #expect(FileManager.default.fileExists(atPath: exampleConfigURL.path))
    }
}
