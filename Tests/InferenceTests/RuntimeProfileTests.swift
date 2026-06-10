import Foundation
@testable import Inference
import LLMServerModels
import Testing

struct RuntimeProfileTests {
    @Test("RuntimeProfile encodes stable raw values")
    func codableRoundTrip() throws {
        let data = try JSONEncoder().encode(RuntimeProfile.balanced)
        #expect(String(data: data, encoding: .utf8) == #""balanced""#)

        let decoded = try JSONDecoder().decode(RuntimeProfile.self, from: data)
        #expect(decoded == .balanced)
    }

    @Test("RuntimeProfile fast maps to expected overrides")
    func fastProfileOverrides() {
        let overrides = RuntimeProfile.fast.overrides
        #expect(overrides.kvBits == nil)
        #expect(overrides.maxKV == 4096)
        #expect(overrides.prefillStep == 512)
    }

    @Test("RuntimeProfile balanced maps to nil overrides")
    func balancedProfileOverrides() {
        let overrides = RuntimeProfile.balanced.overrides
        #expect(overrides.kvBits == nil)
        #expect(overrides.maxKV == nil)
        #expect(overrides.prefillStep == nil)
    }

    @Test("RuntimeProfile longContext maps to quantized KV overrides")
    func longContextProfileOverrides() {
        let overrides = RuntimeProfile.longContext.overrides
        #expect(overrides.kvBits == 8)
        #expect(overrides.maxKV == 32768)
        #expect(overrides.prefillStep == 4096)
    }

    @Test("RuntimeProfile agent maps to conservative overrides")
    func agentProfileOverrides() {
        let overrides = RuntimeProfile.agent.overrides
        #expect(overrides.kvBits == 8)
        #expect(overrides.maxKV == 8192)
        #expect(overrides.prefillStep == 1024)
    }

    @Test("Explicit overrides take precedence over profile defaults")
    func explicitOverridesWin() {
        let config = RuntimeConfig.snapshot(
            systemRAMBytes: 64 * 1024 * 1024 * 1024,
            modelWeightsBytes: 0,
            policy: .auto,
            overrides: .init(profile: .fast)
        )
        #expect(config.maxKV == 4096)
        #expect(config.prefillStep == 512)

        let overridden = RuntimeConfig.snapshot(
            systemRAMBytes: 64 * 1024 * 1024 * 1024,
            modelWeightsBytes: 0,
            policy: .auto,
            overrides: .init(maxKV: 16384, prefillStep: 2048)
        )
        #expect(overridden.maxKV == 16384)
        #expect(overridden.prefillStep == 2048)
    }

    @Test("Profile defaults combine with explicit runtime overrides")
    func profileDefaultsCombineWithExplicitOverrides() {
        let config = RuntimeConfig.snapshot(
            systemRAMBytes: 64 * 1024 * 1024 * 1024,
            modelWeightsBytes: 0,
            policy: .auto,
            overrides: .init(profile: .longContext, maxKV: 16384)
        )

        #expect(config.kvBits == 8)
        #expect(config.quantStart == 0)
        #expect(config.maxKV == 16384)
        #expect(config.prefillStep == 4096)
    }
}
