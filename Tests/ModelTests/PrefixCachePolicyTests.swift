import Foundation
import LLMServerModels
import Testing

struct PrefixCachePolicyTests {
    @Test("PrefixCachePolicy clamps retention to at least one entry")
    func clampsRetentionMinimum() {
        let policy = PrefixCachePolicy(maxPrefixCachesPerModel: 0, maxPrefixKeyTokens: 512)
        #expect(policy.maxPrefixCachesPerModel == 1)
    }

    @Test("PrefixCachePolicy allows zero maxPrefixKeyTokens")
    func allowsZeroKeyTokens() {
        let policy = PrefixCachePolicy(maxPrefixCachesPerModel: 2, maxPrefixKeyTokens: 0)
        #expect(policy.maxPrefixKeyTokens == 0)
    }

    @Test("ServerConfig decodes maxPrefixKeyTokens zero")
    func serverConfigDecodesZeroKeyTokens() throws {
        let json = """
        {
          "port": 5801,
          "modelsDirectory": "/tmp/models",
          "maxPrefixKeyTokens": 0
        }
        """
        let config = try JSONDecoder().decode(ServerConfig.self, from: Data(json.utf8))
        #expect(config.maxPrefixKeyTokens == 0)
    }

    @Test("PrefixCachePolicy init from ServerConfig preserves values")
    func initFromServerConfig() {
        let config = ServerConfig(maxPrefixCachesPerModel: 3, maxPrefixKeyTokens: 1024)
        let policy = PrefixCachePolicy(config: config)
        #expect(policy.maxPrefixCachesPerModel == 3)
        #expect(policy.maxPrefixKeyTokens == 1024)
    }

    @Test("SettingsPatchDTO round-trips prefix cache policy fields")
    func settingsPatchRoundTrip() throws {
        var patch = SettingsPatchDTO()
        patch.maxPrefixCachesPerModel = 4
        patch.maxPrefixKeyTokens = 0
        let data = try JSONEncoder().encode(patch)
        let decoded = try JSONDecoder().decode(SettingsPatchDTO.self, from: data)
        let applied = decoded.apply(to: ServerConfig())
        #expect(applied.maxPrefixCachesPerModel == 4)
        #expect(applied.maxPrefixKeyTokens == 0)
    }
}
