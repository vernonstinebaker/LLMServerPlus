import Foundation
import LLMServerModels
import Testing

struct SettingsDTOTests {
    @Test("SettingsDTO round-trips localWiredLimitMB from ServerConfig")
    func dtoRoundTripsWiredLimit() {
        let config = ServerConfig(localWiredLimitMB: 4096)
        let dto = SettingsDTO(from: config)
        #expect(dto.localWiredLimitMB == 4096)
        let applied = dto.apply(to: ServerConfig())
        #expect(applied.localWiredLimitMB == 4096)
    }

    @Test("SettingsDTO preserves nil localWiredLimitMB")
    func dtoPreservesNilWiredLimit() {
        let config = ServerConfig()
        let dto = SettingsDTO(from: config)
        #expect(dto.localWiredLimitMB == nil)
        let applied = dto.apply(to: ServerConfig())
        #expect(applied.localWiredLimitMB == nil)
    }

    @Test("SettingsDTO encode/decode round-trip with localWiredLimitMB")
    func dtoCodableRoundTrip() throws {
        let config = ServerConfig(localWiredLimitMB: 8192)
        let dto = SettingsDTO(from: config)
        let data = try JSONCoding.encode(dto)
        let decoded = try JSONCoding.decode(SettingsDTO.self, from: data)
        #expect(decoded.localWiredLimitMB == 8192)
    }

    @Test("SettingsDTO decode without localWiredLimitMB defaults to nil")
    func dtoDecodeWithoutWiredLimit() throws {
        let json = Data(
            #"{"port":5801,"modelsDirectory":"/tmp","allowedOrigins":["*"],"trustLoopback":true,"listenHost":"127.0.0.1","mcpEnabled":false,"logLevel":"info","modelIdleTimeoutSeconds":600,"maxCachedModels":2,"maxConcurrentInferenceSlots":1,"maxInferenceQueueDepth":10}"#
                .utf8
        )
        let decoded = try JSONCoding.decode(SettingsDTO.self, from: json)
        #expect(decoded.localWiredLimitMB == nil)
    }

    @Test("SettingsPatchDTO apply localWiredLimitMB to config")
    func patchAppliesWiredLimit() {
        var patch = SettingsPatchDTO()
        patch.localWiredLimitMB = .some(4096)
        let config = ServerConfig()
        let result = patch.apply(to: config)
        #expect(result.localWiredLimitMB == 4096)
    }

    @Test("SettingsPatchDTO apply nil localWiredLimitMB clears wired limit")
    func patchClearsWiredLimit() {
        var patch = SettingsPatchDTO()
        patch.localWiredLimitMB = .some(nil)
        let config = ServerConfig(localWiredLimitMB: 4096)
        let result = patch.apply(to: config)
        #expect(result.localWiredLimitMB == nil)
    }

    @Test("SettingsPatchDTO absent localWiredLimitMB preserves existing value")
    func patchAbsentWiredLimitPreserves() {
        let patch = SettingsPatchDTO()
        let config = ServerConfig(localWiredLimitMB: 4096)
        let result = patch.apply(to: config)
        #expect(result.localWiredLimitMB == 4096)
    }

    @Test("SettingsPatchDTO encode/decode round-trip with localWiredLimitMB value")
    func patchCodableValueRoundTrip() throws {
        var patch = SettingsPatchDTO()
        patch.localWiredLimitMB = .some(4096)
        let data = try JSONCoding.encode(patch)
        let decoded = try JSONCoding.decode(SettingsPatchDTO.self, from: data)
        #expect(decoded.localWiredLimitMB != nil)
        if let outer = decoded.localWiredLimitMB, let value = outer {
            #expect(value == 4096)
        }
    }

    @Test("SettingsPatchDTO encode with localWiredLimitMB null produces null in JSON")
    func patchEncodeNullWiredLimit() throws {
        var patch = SettingsPatchDTO()
        patch.localWiredLimitMB = .some(nil)
        let data = try JSONCoding.encode(patch)
        let jsonString = try #require(String(data: data, encoding: .utf8))
        #expect(jsonString.contains(#""localWiredLimitMB":null"#))
    }
}
