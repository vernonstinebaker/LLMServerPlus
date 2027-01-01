import Foundation
import LLMServerModels
import Testing

struct ServerConfigTests {
    @Test("authorized request carries configured bearer token")
    func authorizedRequestUsesConfiguredToken() throws {
        let config = ServerConfig(authToken: "test-token")
        let url = try #require(config.localURL(path: "/settings"))
        let request = config.authorizedRequest(url: url, method: "PUT", timeoutInterval: 15)

        #expect(request.httpMethod == "PUT")
        #expect(request.timeoutInterval == 15)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
    }

    @Test("authorized request omits bearer token when authentication is disabled")
    func authorizedRequestWithoutToken() throws {
        let config = ServerConfig()
        let url = try #require(config.localURL(path: "/settings"))

        #expect(config.authorizedRequest(url: url).value(forHTTPHeaderField: "Authorization") == nil)
    }

    private func makeUniqueConfigPath() -> String {
        NSTemporaryDirectory() + "llmserverplus-config-\(UUID().uuidString).json"
    }

    @Test("Default values")
    func defaults() {
        // Use explicit models dir to avoid env var interference
        let config = ServerConfig(modelsDirectory: "/tmp/test-models")
        #expect(config.port == ServerConfig.defaultPort)
        #expect(config.modelsDirectory == "/tmp/test-models")
        #expect(config.authToken == nil)
        #expect(config.allowedOrigins == ["*"])
        #expect(config.trustLoopback == true)
        #expect(config.mcpEnabled == false)
        #expect(config.mcpServers.isEmpty)
        #expect(config.maxConcurrentInferenceSlots == 1)
        #expect(config.maxInferenceQueueDepth == 10)
        #expect(config.localTopP == nil)
        #expect(config.localKVBits == nil)
        #expect(config.localKVGroupSize == nil)
        #expect(config.localQuantizedKVStart == nil)
        #expect(config.localMaxKVSize == nil)
        #expect(config.localPrefillStepSize == nil)
        #expect(config.localWiredLimitMB == nil)
        #expect(config.distributedInference.mode == .off)
        #expect(config.distributedInference.discoveryEnabled == false)
        #expect(config.distributedInference.trustMode == .tofu)
    }

    @Test("Custom initialization")
    func customInit() {
        let config = ServerConfig(
            port: 8080,
            modelsDirectory: "/custom/path",
            authToken: "secret",
            allowedOrigins: ["https://example.com"],
            trustLoopback: false,
            mcpEnabled: true,
            mcpServers: [.init(name: "playwright", transport: .streamableHTTP, url: "http://localhost:8931/mcp")]
        )
        #expect(config.port == 8080)
        #expect(config.modelsDirectory == "/custom/path")
        #expect(config.authToken == "secret")
        #expect(config.allowedOrigins == ["https://example.com"])
        #expect(config.trustLoopback == false)
        #expect(config.mcpEnabled == true)
        #expect(config.mcpServers.count == 1)
    }

    @Test("enableCompiledBatchDecodeMultiSlot defaults to false and round-trips")
    func compiledBatchDecodeMultiSlotFlag() throws {
        let config = ServerConfig(modelsDirectory: "/tmp/models")
        #expect(!config.enableCompiledBatchDecodeMultiSlot)

        let optedIn = config.with(enableCompiledBatchDecodeMultiSlot: true)
        #expect(optedIn.enableCompiledBatchDecodeMultiSlot)
        #expect(!config.enableCompiledBatchDecodeMultiSlot, "with() must not mutate the receiver")

        let data = try JSONCoding.encode(optedIn)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.enableCompiledBatchDecodeMultiSlot)

        let plain = ServerConfig(modelsDirectory: "/tmp/models")
        let plainData = try JSONCoding.encode(plain)
        let plainDecoded = try JSONCoding.decode(ServerConfig.self, from: plainData)
        #expect(!plainDecoded.enableCompiledBatchDecodeMultiSlot, "absent key must decode to false")
    }

    @Test("enablePromptLookup defaults to false and round-trips through ServerConfig and Settings DTOs")
    func enablePromptLookupFlag() throws {
        let config = ServerConfig(modelsDirectory: "/tmp/models")
        #expect(!config.enablePromptLookup)

        let optedIn = config.with(enablePromptLookup: true)
        #expect(optedIn.enablePromptLookup)
        #expect(!config.enablePromptLookup)

        let data = try JSONCoding.encode(optedIn)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.enablePromptLookup)

        let dto = SettingsDTO(from: optedIn)
        #expect(dto.enablePromptLookup)
        #expect(dto.apply(to: config).enablePromptLookup)

        var patch = SettingsPatchDTO()
        patch.enablePromptLookup = true
        let patchData = try JSONCoding.encode(patch)
        let decodedPatch = try JSONCoding.decode(SettingsPatchDTO.self, from: patchData)
        #expect(decodedPatch.enablePromptLookup == true)
        #expect(decodedPatch.apply(to: config).enablePromptLookup)
    }

    @Test("Config Codable round-trip")
    func codableRoundTrip() throws {
        let config = ServerConfig(
            port: 9090,
            modelsDirectory: "/test",
            authToken: "tok",
            allowedOrigins: ["*"],
            trustLoopback: true,
            mcpEnabled: true,
            mcpServers: [.init(name: "webdav", transport: .stdio, command: "~/bin/webdav-mcp")],
            maxConcurrentInferenceSlots: 4,
            maxInferenceQueueDepth: 20,
            localTopP: 0.85,
            localKVBits: 8,
            localKVGroupSize: 128,
            localQuantizedKVStart: 1024,
            localMaxKVSize: 16384,
            localPrefillStepSize: 2048,
            distributedInference: .init(
                mode: .replica,
                discoveryEnabled: true,
                trustMode: .allowlist,
                allowedPeerFingerprints: ["peer-a"],
                staticPeers: [.init(host: "192.0.2.2", port: 7000)]
            )
        )
        let data = try JSONCoding.encode(config)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.port == 9090)
        #expect(decoded.modelsDirectory == "/test")
        #expect(decoded.authToken == "tok")
        #expect(decoded.allowedOrigins == ["*"])
        #expect(decoded.mcpEnabled == true)
        #expect(decoded.mcpServers.count == 1)
        #expect(decoded.maxConcurrentInferenceSlots == 4)
        #expect(decoded.maxInferenceQueueDepth == 20)
        #expect(decoded.localTopP == 0.85)
        #expect(decoded.localKVBits == 8)
        #expect(decoded.localKVGroupSize == 128)
        #expect(decoded.localQuantizedKVStart == 1024)
        #expect(decoded.localMaxKVSize == 16384)
        #expect(decoded.localPrefillStepSize == 2048)
        #expect(decoded.distributedInference.mode == .replica)
        #expect(decoded.distributedInference.discoveryEnabled == true)
        #expect(decoded.distributedInference.trustMode == .allowlist)
        #expect(decoded.distributedInference.allowedPeerFingerprints == ["peer-a"])
        #expect(decoded.distributedInference.staticPeers == [.init(host: "192.0.2.2", port: 7000)])
    }

    @Test("with() returns new instance with changed values")
    func withBuilder() {
        let config = ServerConfig(port: ServerConfig.defaultPort, modelsDirectory: "/a")
        let modified = config.with(port: 8080, modelsDirectory: "/b")
        #expect(modified.port == 8080)
        #expect(modified.modelsDirectory == "/b")
        #expect(config.port == ServerConfig.defaultPort)
        #expect(config.modelsDirectory == "/a")
    }

    @Test("load(from:) returns default when no config file exists")
    func loadDefault() {
        let result = ServerConfig.load(from: makeUniqueConfigPath())
        switch result {
        case let .success(config):
            #expect(config.port == ServerConfig.defaultPort)
        case let .failure(error):
            Issue.record("Expected success, got \(error)")
        }
    }

    @Test("save(to:) writes human-readable JSON")
    func saveWritesPrettyPrintedJSON() throws {
        let path = makeUniqueConfigPath()
        let config = ServerConfig(port: 5801, modelsDirectory: "/tmp/test-models", mcpEnabled: true)

        try config.save(to: path)
        let data = try #require(FileManager.default.contents(atPath: path))
        let json = try #require(String(data: data, encoding: .utf8))

        #expect(json.contains("\n"))
        #expect(json.contains("  \"port\" : 5801"))
        #expect(json.contains("  \"modelsDirectory\" : \"/tmp/test-models\""))
    }

    @Test("logLevel defaults to info")
    func logLevelDefault() {
        let config = ServerConfig()
        #expect(config.logLevel == .info)
    }

    @Test("logLevel round-trip via Codable")
    func logLevelCodable() throws {
        let config = ServerConfig(logLevel: .debug)
        let data = try JSONCoding.encode(config)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.logLevel == .debug)
    }

    @Test("logLevel defaults to info when missing from JSON")
    func logLevelDecodesDefault() throws {
        let json = Data(#"{"port":5801}"#.utf8)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: json)
        #expect(decoded.logLevel == .info)
    }

    @Test("maxConcurrentInferenceSlots defaults to 1")
    func defaultMaxConcurrentInferenceSlots() {
        let config = ServerConfig()
        #expect(config.maxConcurrentInferenceSlots == 1)
    }

    @Test("maxInferenceQueueDepth defaults to 10")
    func defaultMaxInferenceQueueDepth() {
        let config = ServerConfig()
        #expect(config.maxInferenceQueueDepth == 10)
    }

    @Test("maxConcurrentInferenceSlots round-trips through JSON")
    func roundTripMaxConcurrentInferenceSlots() throws {
        let config = ServerConfig(maxConcurrentInferenceSlots: 3)
        let data = try JSONCoding.encode(config)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.maxConcurrentInferenceSlots == 3)
    }

    @Test("maxInferenceQueueDepth round-trips through JSON")
    func roundTripMaxInferenceQueueDepth() throws {
        let config = ServerConfig(maxInferenceQueueDepth: 25)
        let data = try JSONCoding.encode(config)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.maxInferenceQueueDepth == 25)
    }

    @Test("decoding config without new fields falls back to defaults")
    func backwardCompatNewConcurrencyFields() throws {
        let json = Data(#"{"port":5801}"#.utf8)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: json)
        #expect(decoded.maxConcurrentInferenceSlots == 1)
        #expect(decoded.maxInferenceQueueDepth == 10)
    }

    @Test("with(maxConcurrentInferenceSlots:) produces updated copy")
    func withMaxConcurrentInferenceSlots() {
        let config = ServerConfig()
        let modified = config.with(maxConcurrentInferenceSlots: 4)
        #expect(modified.maxConcurrentInferenceSlots == 4)
        #expect(config.maxConcurrentInferenceSlots == 1)
    }

    @Test("with(maxInferenceQueueDepth:) produces updated copy")
    func withMaxInferenceQueueDepth() {
        let config = ServerConfig()
        let modified = config.with(maxInferenceQueueDepth: 50)
        #expect(modified.maxInferenceQueueDepth == 50)
        #expect(config.maxInferenceQueueDepth == 10)
    }

    @Test("decoding maxConcurrentInferenceSlots <= 0 clamps to 1")
    func clampsConcurrentSlotsToMinimum() throws {
        let json = Data(#"{"maxConcurrentInferenceSlots":0}"#.utf8)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: json)
        #expect(decoded.maxConcurrentInferenceSlots == 1)
    }

    @Test("decoding maxInferenceQueueDepth < 0 clamps to 0")
    func clampsQueueDepthToMinimum() throws {
        let json = Data(#"{"maxInferenceQueueDepth":-5}"#.utf8)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: json)
        #expect(decoded.maxInferenceQueueDepth == 0)
    }

    @Test("kvCachePolicy defaults to .auto")
    func kvCachePolicyDefault() {
        let config = ServerConfig()
        #expect(config.kvCachePolicy == .auto)
    }

    @Test("kvCachePolicy round-trips through JSON")
    func kvCachePolicyRoundTrip() throws {
        let config = ServerConfig(kvCachePolicy: .int8)
        let data = try JSONCoding.encode(config)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.kvCachePolicy == .int8)
    }

    @Test("kvCachePolicy .none round-trips through JSON")
    func kvCachePolicyNoneRoundTrip() throws {
        let config = ServerConfig(kvCachePolicy: .disabled)
        let data = try JSONCoding.encode(config)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.kvCachePolicy == .disabled)
    }

    @Test("decoding config without kvCachePolicy falls back to .auto")
    func kvCachePolicyBackwardCompat() throws {
        let json = Data(#"{"port":5801}"#.utf8)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: json)
        #expect(decoded.kvCachePolicy == .auto)
    }

    @Test("local runtime overrides round-trip through JSON")
    func localRuntimeOverridesRoundTrip() throws {
        let config = ServerConfig(
            localTopP: 0.92,
            localKVBits: 8,
            localKVGroupSize: 64,
            localQuantizedKVStart: 512,
            localMaxKVSize: 8192,
            localPrefillStepSize: 1024
        )
        let data = try JSONCoding.encode(config)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.localTopP == 0.92)
        #expect(decoded.localKVBits == 8)
        #expect(decoded.localKVGroupSize == 64)
        #expect(decoded.localQuantizedKVStart == 512)
        #expect(decoded.localMaxKVSize == 8192)
        #expect(decoded.localPrefillStepSize == 1024)
    }

    @Test("localWiredLimitMB round-trips through JSON")
    func localWiredLimitMBRoundTrip() throws {
        let config = ServerConfig(localWiredLimitMB: 4096)
        let data = try JSONCoding.encode(config)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.localWiredLimitMB == 4096)
    }

    @Test("localStreamMode round-trips through JSON")
    func localStreamModeRoundTrip() throws {
        let config = ServerConfig(localStreamMode: .threadDefaultStream)
        let data = try JSONCoding.encode(config)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.localStreamMode == .threadDefaultStream)
    }

    @Test("decoding config without localStreamMode falls back to scoped new stream")
    func localStreamModeBackwardCompat() throws {
        let json = Data(#"{"port":5801}"#.utf8)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: json)
        #expect(decoded.localStreamMode == .scopedNewStream)
    }

    @Test("runtimeProfile round-trips through JSON")
    func runtimeProfileRoundTrip() throws {
        let config = ServerConfig(runtimeProfile: .longContext)
        let data = try JSONCoding.encode(config)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.runtimeProfile == .longContext)
    }

    @Test("speculative decoding configuration defaults off and round-trips")
    func speculativeDecodingConfigurationRoundTrip() throws {
        #expect(ServerConfig().speculativeDecodingProfile == .off)
        let config = ServerConfig(
            speculativeDecodingProfile: .dflash,
            draftModelPaths: ["org/target": "org/drafter"]
        )
        let data = try JSONCoding.encode(config)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.speculativeDecodingProfile == .dflash)
        #expect(decoded.draftModelPaths == ["org/target": "org/drafter"])
    }

    @Test("speculativeBlockSize defaults to 4, round-trips, and clamps")
    func speculativeBlockSizeRoundTrip() throws {
        #expect(ServerConfig().speculativeBlockSize == 4)
        let config = ServerConfig(speculativeBlockSize: 8)
        let data = try JSONCoding.encode(config)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.speculativeBlockSize == 8)

        let missing = try JSONCoding.decode(ServerConfig.self, from: Data(#"{"port":5801}"#.utf8))
        #expect(missing.speculativeBlockSize == 4)

        #expect(ServerConfig(speculativeBlockSize: 0).speculativeBlockSize == 1)
        #expect(ServerConfig(speculativeBlockSize: 16).speculativeBlockSize == 16)
        #expect(ServerConfig(speculativeBlockSize: 17).speculativeBlockSize == 16)
        let clamped = try JSONCoding.decode(ServerConfig.self, from: Data(#"{"speculativeBlockSize":64}"#.utf8))
        #expect(clamped.speculativeBlockSize == 16)
        let modified = ServerConfig().with(speculativeBlockSize: 2)
        #expect(modified.speculativeBlockSize == 2)
        #expect(ServerConfig().speculativeBlockSize == 4)
    }

    @Test("decoding config without runtimeProfile falls back to balanced")
    func runtimeProfileBackwardCompat() throws {
        let json = Data(#"{"port":5801}"#.utf8)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: json)
        #expect(decoded.runtimeProfile == .balanced)
    }

    @Test("with runtimeProfile produces updated copy")
    func withRuntimeProfile() {
        let config = ServerConfig()
        let modified = config.with(runtimeProfile: .agent)
        #expect(modified.runtimeProfile == .agent)
        #expect(config.runtimeProfile == .balanced)
    }

    @Test("decoding config without localWiredLimitMB falls back to nil")
    func localWiredLimitMBBackwardCompat() throws {
        let json = Data(#"{"port":5801}"#.utf8)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: json)
        #expect(decoded.localWiredLimitMB == nil)
    }

    @Test("decoding config without distributed_inference falls back to defaults")
    func distributedInferenceBackwardCompat() throws {
        let json = Data(#"{"port":5801}"#.utf8)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: json)
        #expect(decoded.distributedInference == .init())
    }

    @Test("with local runtime overrides produces updated copy")
    func withLocalRuntimeOverrides() {
        let config = ServerConfig()
        let modified = config.with(
            localTopP: .some(0.88),
            localKVBits: .some(8),
            localKVGroupSize: .some(64),
            localQuantizedKVStart: .some(512),
            localMaxKVSize: .some(4096),
            localPrefillStepSize: .some(1024),
            localWiredLimitMB: .some(8192),
            localStreamMode: .threadDefaultStream
        )
        #expect(modified.localTopP == 0.88)
        #expect(modified.localKVBits == 8)
        #expect(modified.localKVGroupSize == 64)
        #expect(modified.localQuantizedKVStart == 512)
        #expect(modified.localMaxKVSize == 4096)
        #expect(modified.localPrefillStepSize == 1024)
        #expect(modified.localWiredLimitMB == 8192)
        #expect(modified.localStreamMode == .threadDefaultStream)
        #expect(config.localTopP == nil)
    }

    @Test("with distributedInference produces updated copy")
    func withDistributedInference() {
        let config = ServerConfig()
        let distributed = DistributedInferenceConfig(
            mode: .pipelined,
            discoveryEnabled: true,
            trustMode: .denyAll,
            allowedPeerFingerprints: ["abc"],
            staticPeers: [.init(host: "host.local", port: 5801)]
        )
        let modified = config.with(distributedInference: distributed)
        #expect(modified.distributedInference == distributed)
        #expect(config.distributedInference == .init())
    }

    @Test("localURL percent-encodes spaces in path once")
    func localURLEncodesSpacesOnce() {
        let config = ServerConfig(port: 5801, modelsDirectory: "/tmp", listenHost: "127.0.0.1")
        let url = config.localURL(path: "/v1/providers/Command Code/models")
        #expect(url?.absoluteString == "http://127.0.0.1:5801/v1/providers/Command%20Code/models")
    }

    @Test("localURL percent-encodes a pre-encoded path a second time")
    func localURLDoubleEncodesAlreadyEncodedSpaces() {
        let config = ServerConfig(port: 5801, modelsDirectory: "/tmp", listenHost: "127.0.0.1")
        let url = config.localURL(path: "/v1/providers/Command%20Code/models")
        #expect(url?.absoluteString == "http://127.0.0.1:5801/v1/providers/Command%2520Code/models")
    }
}

@Test("maxPromptTokens and maxQueueWaitMs default to nil and round-trip")
func admissionBoundsDefaultAndRoundTrip() throws {
    let config = ServerConfig(modelsDirectory: "/tmp/models")
    #expect(config.maxPromptTokens == nil)
    #expect(config.maxQueueWaitMs == nil)

    let legacy = Data(#"{"port":5801,"modelsDirectory":"/tmp/models"}"#.utf8)
    let legacyDecoded = try JSONCoding.decode(ServerConfig.self, from: legacy)
    #expect(legacyDecoded.maxPromptTokens == nil, "legacy config must decode without the keys")
    #expect(legacyDecoded.maxQueueWaitMs == nil)

    let bounded = config.with(maxPromptTokens: 45000, maxQueueWaitMs: 1500.0)
    #expect(bounded.maxPromptTokens == 45000)
    #expect(bounded.maxQueueWaitMs == 1500.0)
    #expect(config.maxPromptTokens == nil, "with() must not mutate the receiver")

    let cleared = bounded.with(maxPromptTokens: .some(nil))
    #expect(cleared.maxPromptTokens == nil, "explicit null clears the bound")

    let data = try JSONCoding.encode(bounded)
    let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
    #expect(decoded.maxPromptTokens == 45000)
    #expect(decoded.maxQueueWaitMs == 1500.0)
}

@Test("admission bounds reject non-positive values at the decision layer")
func admissionBoundsDecisionLayer() {
    let config = ServerConfig(modelsDirectory: "/tmp/models", maxPromptTokens: 100)
    #expect(config.maxPromptTokens == 100)
    #expect(config.maxQueueWaitMs == nil, "nil queue bound stays disabled")
}

@Test("carried-session settings default and round-trip")
func carriedSessionSettingsDefaultAndRoundTrip() throws {
    let config = ServerConfig(modelsDirectory: "/tmp/models")
    #expect(config.implicitSessionReuseFromUser == true)
    #expect(config.implicitSessionReuseFromPrefix == false)
    #expect(config.maxCarriedSessions == 1)

    let legacy = Data(#"{"port":5801,"modelsDirectory":"/tmp/models"}"#.utf8)
    let legacyDecoded = try JSONCoding.decode(ServerConfig.self, from: legacy)
    #expect(legacyDecoded.implicitSessionReuseFromUser == true, "legacy config must decode with defaults")
    #expect(legacyDecoded.implicitSessionReuseFromPrefix == false)
    #expect(legacyDecoded.maxCarriedSessions == 1)

    let tuned = config.with(
        implicitSessionReuseFromUser: false,
        implicitSessionReuseFromPrefix: true,
        maxCarriedSessions: 2
    )
    #expect(tuned.implicitSessionReuseFromUser == false)
    #expect(tuned.implicitSessionReuseFromPrefix == true)
    #expect(tuned.maxCarriedSessions == 2)
    #expect(config.implicitSessionReuseFromUser == true, "with() must not mutate the receiver")

    let clamped = config.with(maxCarriedSessions: 0)
    #expect(clamped.maxCarriedSessions == 1, "maxCarriedSessions clamps to at least 1")

    let data = try JSONCoding.encode(tuned)
    let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
    #expect(decoded.implicitSessionReuseFromUser == false)
    #expect(decoded.implicitSessionReuseFromPrefix == true)
    #expect(decoded.maxCarriedSessions == 2)
}

@Test("clampInvariants enforces slot, queue, and prefix bounds across init, decode, and with")
func clampInvariantsAcrossEntryPoints() throws {
    let initialized = ServerConfig(
        maxConcurrentInferenceSlots: 0,
        maxInferenceQueueDepth: -3,
        maxPrefixCachesPerModel: 0,
        maxPrefixKeyTokens: -10
    )
    #expect(initialized.maxConcurrentInferenceSlots == 1)
    #expect(initialized.maxInferenceQueueDepth == 0)
    #expect(initialized.maxPrefixCachesPerModel == 1)
    #expect(initialized.maxPrefixKeyTokens == 0)

    let modified = ServerConfig().with(
        maxConcurrentInferenceSlots: -2,
        maxInferenceQueueDepth: -5,
        maxPrefixCachesPerModel: -1,
        maxPrefixKeyTokens: -4
    )
    #expect(modified.maxConcurrentInferenceSlots == 1)
    #expect(modified.maxInferenceQueueDepth == 0)
    #expect(modified.maxPrefixCachesPerModel == 1)
    #expect(modified.maxPrefixKeyTokens == 0)

    let json = Data(
        """
        {"maxConcurrentInferenceSlots":0,"maxInferenceQueueDepth":-1,\
        "maxPrefixCachesPerModel":0,"maxPrefixKeyTokens":-2}
        """.utf8
    )
    let decoded = try JSONCoding.decode(ServerConfig.self, from: json)
    #expect(decoded.maxConcurrentInferenceSlots == 1)
    #expect(decoded.maxInferenceQueueDepth == 0)
    #expect(decoded.maxPrefixCachesPerModel == 1)
    #expect(decoded.maxPrefixKeyTokens == 0)
}
