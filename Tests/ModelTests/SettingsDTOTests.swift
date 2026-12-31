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

    @Test("SettingsDTO round-trips localStreamMode")
    func dtoRoundTripsLocalStreamMode() throws {
        let config = ServerConfig(localStreamMode: .reusedTaskLocalStream)
        let dto = SettingsDTO(from: config)
        #expect(dto.localStreamMode == .reusedTaskLocalStream)

        let data = try JSONCoding.encode(dto)
        let decoded = try JSONCoding.decode(SettingsDTO.self, from: data)
        #expect(decoded.localStreamMode == .reusedTaskLocalStream)

        let applied = decoded.apply(to: ServerConfig())
        #expect(applied.localStreamMode == .reusedTaskLocalStream)
    }

    @Test("SettingsDTO round-trips runtimeProfile")
    func dtoRoundTripsRuntimeProfile() throws {
        let config = ServerConfig(runtimeProfile: .longContext)
        let dto = SettingsDTO(from: config)
        #expect(dto.runtimeProfile == .longContext)

        let data = try JSONCoding.encode(dto)
        let decoded = try JSONCoding.decode(SettingsDTO.self, from: data)
        #expect(decoded.runtimeProfile == .longContext)

        let applied = decoded.apply(to: ServerConfig())
        #expect(applied.runtimeProfile == .longContext)
    }

    @Test("Settings DTO and patch persist speculative decoding profile and draft mappings")
    func speculativeSettingsRoundTrip() throws {
        let paths = ["org/target": "org/drafter"]
        let config = ServerConfig(speculativeDecodingProfile: .ddtree, draftModelPaths: paths)
        let data = try JSONCoding.encode(SettingsDTO(from: config))
        let decoded = try JSONCoding.decode(SettingsDTO.self, from: data)
        #expect(decoded.speculativeDecodingProfile == .ddtree)
        #expect(decoded.draftModelPaths == paths)
        #expect(decoded.apply(to: ServerConfig()).draftModelPaths == paths)

        var patch = SettingsPatchDTO()
        patch.speculativeDecodingProfile = .dflash
        patch.draftModelPaths = paths
        let patched = patch.apply(to: ServerConfig())
        #expect(patched.speculativeDecodingProfile == .dflash)
        #expect(patched.draftModelPaths == paths)
    }

    @Test("Settings DTO and patch persist speculativeBlockSize")
    func speculativeBlockSizeSettingsRoundTrip() throws {
        let config = ServerConfig(speculativeBlockSize: 8)
        let data = try JSONCoding.encode(SettingsDTO(from: config))
        let decoded = try JSONCoding.decode(SettingsDTO.self, from: data)
        #expect(decoded.speculativeBlockSize == 8)
        #expect(decoded.apply(to: ServerConfig()).speculativeBlockSize == 8)

        var patch = SettingsPatchDTO()
        patch.speculativeBlockSize = 2
        let patched = patch.apply(to: ServerConfig())
        #expect(patched.speculativeBlockSize == 2)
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

    @Test("SettingsDTO round-trips distributedInference from ServerConfig")
    func dtoRoundTripsDistributedInference() {
        let distributed = DistributedInferenceConfig(
            mode: .replica,
            discoveryEnabled: true,
            trustMode: .allowlist,
            allowedPeerFingerprints: ["peer-a"],
            staticPeers: [.init(host: "192.0.2.2", port: 7000)]
        )
        let config = ServerConfig(distributedInference: distributed)
        let dto = SettingsDTO(from: config)
        #expect(dto.distributedInference == distributed)
        let applied = dto.apply(to: ServerConfig())
        #expect(applied.distributedInference == distributed)
    }

    @Test("SettingsDTO decode without distributedInference defaults to config default")
    func dtoDecodeWithoutDistributedInference() throws {
        let json = Data(
            #"{"port":5801,"modelsDirectory":"/tmp","allowedOrigins":["*"],"trustLoopback":true,"listenHost":"127.0.0.1","mcpEnabled":false,"logLevel":"info","modelIdleTimeoutSeconds":600,"maxCachedModels":2,"maxConcurrentInferenceSlots":1,"maxInferenceQueueDepth":10}"#
                .utf8
        )
        let decoded = try JSONCoding.decode(SettingsDTO.self, from: json)
        #expect(decoded.distributedInference == .init())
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

    @Test("SettingsPatchDTO applies localStreamMode")
    func patchAppliesLocalStreamMode() {
        var patch = SettingsPatchDTO()
        patch.localStreamMode = .threadDefaultStream
        let result = patch.apply(to: ServerConfig())
        #expect(result.localStreamMode == .threadDefaultStream)
    }

    @Test("SettingsPatchDTO absent localStreamMode preserves existing value")
    func patchAbsentLocalStreamModePreserves() {
        let patch = SettingsPatchDTO()
        let result = patch.apply(to: ServerConfig(localStreamMode: .reusedTaskLocalStream))
        #expect(result.localStreamMode == .reusedTaskLocalStream)
    }

    @Test("SettingsPatchDTO applies runtimeProfile")
    func patchAppliesRuntimeProfile() {
        var patch = SettingsPatchDTO()
        patch.runtimeProfile = .agent
        let result = patch.apply(to: ServerConfig())
        #expect(result.runtimeProfile == .agent)
    }

    @Test("SettingsPatchDTO absent runtimeProfile preserves existing value")
    func patchAbsentRuntimeProfilePreserves() {
        let patch = SettingsPatchDTO()
        let result = patch.apply(to: ServerConfig(runtimeProfile: .longContext))
        #expect(result.runtimeProfile == .longContext)
    }

    @Test("SettingsPatchDTO apply distributedInference to config")
    func patchAppliesDistributedInference() {
        let distributed = DistributedInferenceConfig(
            mode: .auto,
            discoveryEnabled: true,
            trustMode: .allowlist,
            allowedPeerFingerprints: ["peer-a"],
            staticPeers: [.init(host: "192.0.2.2", port: 7000)]
        )
        var patch = SettingsPatchDTO()
        patch.distributedInference = distributed
        let result = patch.apply(to: ServerConfig())
        #expect(result.distributedInference == distributed)
    }

    @Test("SettingsPatchDTO absent distributedInference preserves existing value")
    func patchAbsentDistributedInferencePreserves() {
        let distributed = DistributedInferenceConfig(mode: .replica, discoveryEnabled: true)
        let patch = SettingsPatchDTO()
        let result = patch.apply(to: ServerConfig(distributedInference: distributed))
        #expect(result.distributedInference == distributed)
    }

    @Test("SettingsPatchDTO encode/decode round-trip with distributedInference")
    func patchDistributedInferenceRoundTrip() throws {
        let distributed = DistributedInferenceConfig(
            mode: .wired,
            discoveryEnabled: false,
            trustMode: .denyAll,
            allowedPeerFingerprints: ["peer-a", "peer-b"],
            staticPeers: [.init(host: "node-a", port: 9000)]
        )
        var patch = SettingsPatchDTO()
        patch.distributedInference = distributed
        let data = try JSONCoding.encode(patch)
        let decoded = try JSONCoding.decode(SettingsPatchDTO.self, from: data)
        #expect(decoded.distributedInference == distributed)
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

@Test("admission bounds persist through settings DTO and patch")
func admissionBoundsSettingsRoundTrip() throws {
    let config = ServerConfig(maxPromptTokens: 45000, maxQueueWaitMs: 1500.0)
    let data = try JSONCoding.encode(SettingsDTO(from: config))
    let decoded = try JSONCoding.decode(SettingsDTO.self, from: data)
    #expect(decoded.maxPromptTokens == 45000)
    #expect(decoded.maxQueueWaitMs == 1500.0)

    var patch = SettingsPatchDTO()
    patch.maxPromptTokens = .some(2000)
    patch.maxQueueWaitMs = .some(250.0)
    let applied = patch.apply(to: ServerConfig())
    #expect(applied.maxPromptTokens == 2000)
    #expect(applied.maxQueueWaitMs == 250.0)

    var clearPatch = SettingsPatchDTO()
    clearPatch.maxPromptTokens = .some(nil)
    let cleared = clearPatch.apply(to: applied)
    #expect(cleared.maxPromptTokens == nil, "explicit null clears the bound")
    #expect(cleared.maxQueueWaitMs == 250.0, "absent patch field keeps the stored value")

    let patchData = try JSONCoding.encode(clearPatch)
    let repatched = try JSONCoding.decode(SettingsPatchDTO.self, from: patchData)
    let reapplied = repatched.apply(to: applied)
    #expect(reapplied.maxPromptTokens == nil, "explicit null survives the round-trip")
    #expect(reapplied.maxQueueWaitMs == 250.0)
}

@Test("SettingsDTO and patch round-trip carried-session settings")
func dtoRoundTripsCarriedSessionSettings() throws {
    let config = ServerConfig(
        modelsDirectory: "/tmp/models",
        implicitSessionReuseFromUser: false,
        implicitSessionReuseFromPrefix: true,
        maxCarriedSessions: 3
    )
    let dto = SettingsDTO(from: config)
    #expect(dto.implicitSessionReuseFromUser == false)
    #expect(dto.implicitSessionReuseFromPrefix == true)
    #expect(dto.maxCarriedSessions == 3)

    let applied = dto.apply(to: ServerConfig(modelsDirectory: "/tmp/models"))
    #expect(applied.implicitSessionReuseFromUser == false)
    #expect(applied.implicitSessionReuseFromPrefix == true)
    #expect(applied.maxCarriedSessions == 3)

    let data = try JSONCoding.encode(dto)
    let decoded = try JSONCoding.decode(SettingsDTO.self, from: data)
    #expect(decoded.implicitSessionReuseFromUser == false)
    #expect(decoded.implicitSessionReuseFromPrefix == true)
    #expect(decoded.maxCarriedSessions == 3)

    var patch = SettingsPatchDTO()
    patch.implicitSessionReuseFromUser = true
    patch.implicitSessionReuseFromPrefix = false
    patch.maxCarriedSessions = 2
    let patched = patch.apply(to: applied)
    #expect(patched.implicitSessionReuseFromUser == true)
    #expect(patched.implicitSessionReuseFromPrefix == false)
    #expect(patched.maxCarriedSessions == 2)

    let omitted = SettingsPatchDTO().apply(to: applied)
    #expect(omitted.implicitSessionReuseFromUser == false, "absent patch fields keep stored values")
    #expect(omitted.maxCarriedSessions == 3)
}

@Test("SettingsDTO apply forwards and clears maxPromptTokens and maxQueueWaitMs")
func dtoAppliesAdmissionBounds() {
    let base = ServerConfig(maxPromptTokens: 4096, maxQueueWaitMs: 500)
    var dto = SettingsDTO(from: base)
    dto.maxPromptTokens = 8192
    dto.maxQueueWaitMs = 1250
    let updated = dto.apply(to: ServerConfig())
    #expect(updated.maxPromptTokens == 8192)
    #expect(updated.maxQueueWaitMs == 1250)
    dto.maxPromptTokens = nil
    dto.maxQueueWaitMs = nil
    let cleared = dto.apply(to: updated)
    #expect(cleared.maxPromptTokens == nil)
    #expect(cleared.maxQueueWaitMs == nil)
}

@Test("SettingsPatchDTO encodes authToken and preserves stored token on null")
func patchAuthTokenEncodeAndNullSemantics() throws {
    let stored = ServerConfig(authToken: "secret")
    var nullPatch = SettingsPatchDTO()
    nullPatch.authToken = .some(nil)
    let nullJSON = try #require(String(data: JSONCoding.encode(nullPatch), encoding: .utf8))
    #expect(nullJSON.contains(#""authToken":null"#))
    let decodedNull = try JSONCoding.decode(SettingsPatchDTO.self, from: Data(#"{"authToken":null}"#.utf8))
    #expect(decodedNull.apply(to: stored).authToken == "secret")
    #expect(SettingsPatchDTO().apply(to: stored).authToken == "secret")

    var clearPatch = SettingsPatchDTO()
    clearPatch.authToken = .some("")
    let decodedClear = try JSONCoding.decode(SettingsPatchDTO.self, from: JSONCoding.encode(clearPatch))
    #expect(decodedClear.apply(to: stored).authToken == nil)

    var setPatch = SettingsPatchDTO()
    setPatch.authToken = .some("new-tok")
    let decodedSet = try JSONCoding.decode(SettingsPatchDTO.self, from: JSONCoding.encode(setPatch))
    #expect(decodedSet.apply(to: stored).authToken == "new-tok")
}
