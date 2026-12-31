import Foundation
@testable import Inference
import LLMServerModels
import MCP
@testable import ServerCore
import Testing

struct LLMServerReloadTests {
    @Test("applyReload updates currentConfig")
    func applyReloadUpdatesCurrentConfig() async throws {
        let initialConfig = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let service = StubReloadModelService()
        let server = LLMServer(config: initialConfig, modelService: service, persist: { _ in })
        let boundPort = try await server.start()

        let updatedConfig = ServerConfig(port: boundPort, listenHost: "127.0.0.1")
        await server.applyReload(config: updatedConfig, mcpService: nil as (any MCPService)?)

        let configAfter = await server.currentConfig
        #expect(configAfter.port == boundPort)

        try await server.stop()
    }

    @Test("applyReload replaces model service for new connections")
    func applyReloadReplacesModelService() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let initialService = StubReloadModelService(tag: "initial")
        let server = LLMServer(config: config, modelService: initialService, persist: { _ in })
        let boundPort = try await server.start()

        let updatedService = StubReloadModelService(tag: "updated")
        let updatedConfig = ServerConfig(port: boundPort, listenHost: "127.0.0.1")
        await server.applyReload(
            config: updatedConfig,
            mcpService: nil as (any MCPService)?,
            modelService: updatedService
        )

        let serviceTag = await server.currentModelServiceTag
        #expect(serviceTag == "updated")

        try await server.stop()
    }

    @Test("applyReload preserves bound port and listenHost regardless of new config values")
    func applyReloadPreservesBoundPortAndHost() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let service = StubReloadModelService()
        let server = LLMServer(config: config, modelService: service, persist: { _ in })
        let boundPort = try await server.start()

        let newConfigWithDifferentPort = ServerConfig(port: 9999, listenHost: "0.0.0.0")
        await server.applyReload(config: newConfigWithDifferentPort, mcpService: nil as (any MCPService)?)

        let configAfter = await server.currentConfig
        #expect(configAfter.port == boundPort)
        #expect(configAfter.listenHost == "127.0.0.1")

        try await server.stop()
    }

    @Test("applyReload stops the previous MCP service before replacing it")
    func applyReloadStopsPreviousMCPService() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1", mcpEnabled: true)
        let initialService = StubReloadModelService()
        let previousMCPService = StubReloadMCPService()
        let replacementMCPService = StubReloadMCPService()
        let server = LLMServer(
            config: config,
            modelService: initialService,
            mcpService: previousMCPService,
            persist: { _ in }
        )
        let boundPort = try await server.start()

        let updatedConfig = ServerConfig(port: boundPort, listenHost: "127.0.0.1", mcpEnabled: true)
        await server.applyReload(config: updatedConfig, mcpService: replacementMCPService)

        #expect(await previousMCPService.stopCount == 1)
        #expect(await replacementMCPService.startCount == 1)

        try await server.stop()
    }

    @Test("modelServiceFactory is called by applyConfig when providers change")
    func modelServiceFactoryCalledOnApplyConfig() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let initialService = StubReloadModelService(tag: "initial")
        let factoryService = StubReloadModelService(tag: "factory-built")
        let factoryCalled = ActorBool()
        let factory: @Sendable (ServerConfig) async -> any ModelService = { _ in
            await factoryCalled.set(true)
            return factoryService
        }
        let server = LLMServer(
            config: config,
            modelService: initialService,
            modelServiceFactory: factory,
            persist: { _ in }
        )
        let boundPort = try await server.start()

        let provider = RemoteProviderConfig(name: "test-provider", baseURL: "https://example.com", apiKey: "key")
        let updatedConfig = ServerConfig(port: boundPort, listenHost: "127.0.0.1", providers: [provider])
        _ = try await server.applyConfig(updatedConfig)

        let wasCalled = await factoryCalled.value
        #expect(wasCalled)
        let serviceTag = await server.currentModelServiceTag
        #expect(serviceTag == "factory-built")

        try await server.stop()
    }

    @Test("remoteModelListerFactory is called by applyConfig and updates remoteModelLister")
    func remoteModelListerFactoryCalledOnApplyConfig() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let initialService = StubReloadModelService(tag: "initial")
        let factoryCalled = ActorBool()
        let listerFactory: @Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]) = { _ in
            await factoryCalled.set(true)
            return { [ModelInfo(id: "factory-model", name: "Factory Model", path: "", sizeBytes: 0)] }
        }
        let server = LLMServer(
            config: config,
            modelService: initialService,
            remoteModelListerFactory: listerFactory,
            persist: { _ in }
        )
        let boundPort = try await server.start()

        let provider = RemoteProviderConfig(name: "test-provider", baseURL: "https://example.com", apiKey: "key")
        let updatedConfig = ServerConfig(port: boundPort, listenHost: "127.0.0.1", providers: [provider])
        _ = try await server.applyConfig(updatedConfig)

        let wasCalled = await factoryCalled.value
        #expect(wasCalled)

        try await server.stop()
    }

    @Test("applyConfig with changed maxConcurrentInferenceSlots replaces the service instance")
    func applyConfigReplacesConcurrentService() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let initialService = StubReloadModelService(tag: "initial")
        let factoryService = StubReloadModelService(tag: "concurrent-built")
        let factoryCalled = ActorBool()
        let factory: @Sendable (ServerConfig) async -> any ModelService = { _ in
            await factoryCalled.set(true)
            return factoryService
        }
        let server = LLMServer(
            config: config,
            modelService: initialService,
            modelServiceFactory: factory,
            persist: { _ in }
        )
        let boundPort = try await server.start()

        let updatedConfig = ServerConfig(
            port: boundPort,
            listenHost: "127.0.0.1",
            maxConcurrentInferenceSlots: 4
        )
        _ = try await server.applyConfig(updatedConfig)

        let wasCalled = await factoryCalled.value
        #expect(wasCalled, "modelServiceFactory must be called when maxConcurrentInferenceSlots changes")
        let serviceTag = await server.currentModelServiceTag
        #expect(serviceTag == "concurrent-built")

        try await server.stop()
    }

    @Test("mcpServiceFactory is called by applyConfig when MCP enabled changes")
    func mcpServiceFactoryCalledOnApplyConfig() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1", mcpEnabled: false)
        let initialService = StubReloadModelService()
        let initialMCPService: MCPServiceManager? = nil
        let factoryCalled = ActorBool()
        let factory: @Sendable (ServerConfig) async -> (any MCPService)? = { newConfig in
            await factoryCalled.set(true)
            return newConfig.mcpEnabled
                ? MCPServiceManager(configuredServers: newConfig.mcpServers)
                : nil
        }
        let server = LLMServer(
            config: config,
            modelService: initialService,
            mcpService: initialMCPService,
            mcpServiceFactory: factory,
            persist: { _ in }
        )
        let boundPort = try await server.start()

        let updatedConfig = ServerConfig(
            port: boundPort,
            listenHost: "127.0.0.1",
            mcpEnabled: true,
            mcpServers: [MCPServerConfig(name: "test-mcp", transport: .stdio, command: "echo")]
        )
        _ = try await server.applyConfig(updatedConfig)

        let wasCalled = await factoryCalled.value
        #expect(wasCalled, "mcpServiceFactory must be called when MCP enabled changes")
        let enabledHealth = try await fetchMCPServerHealth(serverName: "test-mcp", port: boundPort)
        #expect(enabledHealth.statusCode == 200, "MCP service should be created when enabled")

        // Test disabling MCP
        let disabledConfig = ServerConfig(
            port: boundPort,
            listenHost: "127.0.0.1",
            mcpEnabled: false,
            mcpServers: [MCPServerConfig(name: "test-mcp", transport: .stdio, command: "echo")]
        )
        _ = try await server.applyConfig(disabledConfig)

        let disabledHealth = try await fetchMCPServerHealth(serverName: "test-mcp", port: boundPort)
        #expect(disabledHealth.statusCode == 404, "MCP service should be nil when disabled")

        try await server.stop()
    }

    @Test("applyConfig stops the previous MCP service when MCP is disabled")
    func applyConfigStopsPreviousMCPServiceWhenDisabled() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1", mcpEnabled: true)
        let initialService = StubReloadModelService()
        let initialMCPService = StubReloadMCPService()
        let server = LLMServer(
            config: config,
            modelService: initialService,
            mcpService: initialMCPService,
            mcpServiceFactory: { newConfig in
                newConfig.mcpEnabled ? StubReloadMCPService() : nil
            },
            persist: { _ in }
        )
        let boundPort = try await server.start()

        let disabledConfig = ServerConfig(port: boundPort, listenHost: "127.0.0.1", mcpEnabled: false)
        _ = try await server.applyConfig(disabledConfig)

        #expect(await initialMCPService.stopCount == 1)
        let disabledHealth = try await fetchMCPServerHealth(serverName: "test-mcp", port: boundPort)
        #expect(disabledHealth.statusCode == 404)

        try await server.stop()
    }

    @Test("applyConfig does not publish when persist fails")
    func applyConfigDoesNotPublishWhenPersistFails() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let initialService = StubReloadModelService(tag: "initial")
        struct PersistError: Error {}
        let server = LLMServer(
            config: config,
            modelService: initialService,
            modelServiceFactory: { _ in StubReloadModelService(tag: "should-not-publish") },
            persist: { _ in throw PersistError() }
        )
        let boundPort = try await server.start()

        let updatedConfig = ServerConfig(port: boundPort, authToken: "new-secret", listenHost: "127.0.0.1")
        do {
            _ = try await server.applyConfig(updatedConfig)
            Issue.record("applyConfig should propagate the persist failure")
        } catch {
            // Expected persist failure leaves prior config active.
        }

        let configAfter = await server.currentConfig
        #expect(configAfter.authToken == nil)
        let serviceTag = await server.currentModelServiceTag
        #expect(serviceTag == "initial")

        try await server.stop()
    }

    @Test("reloadFromDisk applies disk config without persisting")
    func reloadFromDiskAppliesDiskConfigWithoutPersisting() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let diskConfigHolder = DiskConfigHolder(
            config: ServerConfig(port: 0, authToken: "from-disk", listenHost: "127.0.0.1")
        )
        let persistCalls = LockedCounter()
        let server = LLMServer(
            config: config,
            modelService: StubReloadModelService(),
            persist: { _ in persistCalls.increment() },
            diskLoader: { diskConfigHolder.load() }
        )
        let boundPort = try await server.start()

        diskConfigHolder.update(ServerConfig(port: boundPort, authToken: "edited", listenHost: "127.0.0.1"))
        try await server.reloadFromDisk()

        let configAfter = await server.currentConfig
        #expect(configAfter.authToken == "edited")
        #expect(configAfter.port == boundPort)
        let writes = persistCalls.read()
        #expect(writes == 0, "disk-backed reload must not write back to disk")

        try await server.stop()
    }

    @Test("reloadFromDisk throws and keeps current config when disk is unavailable")
    func reloadFromDiskThrowsWhenDiskUnavailable() async throws {
        let config = ServerConfig(port: 0, authToken: "current", listenHost: "127.0.0.1")
        let server = LLMServer(
            config: config,
            modelService: StubReloadModelService(),
            persist: { _ in },
            diskLoader: { nil }
        )
        _ = try await server.start()

        do {
            try await server.reloadFromDisk()
            Issue.record("reloadFromDisk should throw when disk config is unavailable")
        } catch let error as ServerError {
            if case .reloadFailed = error {} else {
                Issue.record("expected .reloadFailed, got \(error)")
            }
        }

        let configAfter = await server.currentConfig
        #expect(configAfter.authToken == "current")

        try await server.stop()
    }

    @Test("shutdown response flushes before process termination")
    func shutdownFlushes200BeforeTermination() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let terminatorCalls = LockedCounter()
        let server = LLMServer(
            config: config,
            modelService: StubReloadModelService(),
            persist: { _ in },
            processTerminator: { terminatorCalls.increment() }
        )
        let boundPort = try await server.start()

        var shutdownRequest = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(boundPort)/v1/shutdown")))
        shutdownRequest.httpMethod = "POST"
        let (data, response) = try await URLSession.shared.data(for: shutdownRequest)
        let status = try #require(response as? HTTPURLResponse)
        #expect(status.statusCode == 200, "shutdown response must reach the client before termination")
        let body = String(data: data, encoding: .utf8) ?? ""
        #expect(body.contains("shutting_down"))

        let deadline = ContinuousClock.now + .seconds(2)
        var terminations = 0
        while ContinuousClock.now < deadline {
            terminations = terminatorCalls.read()
            if terminations == 1 {
                break
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(terminations == 1, "process terminator must fire after the response flush")

        try await server.stop()
    }

    @Test("HTTP reload route serves the edited disk config as live")
    func httpReloadServesEditedDiskConfig() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let diskConfigHolder = DiskConfigHolder(config: config)
        let persistCalls = LockedCounter()
        let server = LLMServer(
            config: config,
            modelService: StubReloadModelService(),
            persist: { _ in persistCalls.increment() },
            diskLoader: { diskConfigHolder.load() }
        )
        let boundPort = try await server.start()

        diskConfigHolder.update(
            ServerConfig(port: boundPort, listenHost: "127.0.0.1", maxConcurrentInferenceSlots: 7)
        )

        let reloadURL = try #require(URL(string: "http://127.0.0.1:\(boundPort)/v1/reload"))
        var reloadRequest = URLRequest(url: reloadURL)
        reloadRequest.httpMethod = "POST"
        let (_, reloadResponse) = try await URLSession.shared.data(for: reloadRequest)
        #expect((reloadResponse as? HTTPURLResponse)?.statusCode == 200)

        let settingsURL = try #require(URL(string: "http://127.0.0.1:\(boundPort)/v1/settings"))
        let (settingsData, settingsResponse) = try await URLSession.shared.data(from: settingsURL)
        #expect((settingsResponse as? HTTPURLResponse)?.statusCode == 200)
        let settingsBody = String(data: settingsData, encoding: .utf8) ?? ""
        #expect(settingsBody.contains("7"), "reloaded disk value must be live: \(settingsBody)")

        let writes = persistCalls.read()
        #expect(writes == 0)

        try await server.stop()
    }

    @Test("concurrent reloads and requests never observe a torn snapshot")
    func concurrentReloadsAndRequestsStayCoherent() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let server = LLMServer(config: config, modelService: StubReloadModelService(), persist: { _ in })
        let boundPort = try await server.start()

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for index in 0 ..< 20 {
                    let newConfig = ServerConfig(
                        port: boundPort,
                        listenHost: "127.0.0.1",
                        maxConcurrentInferenceSlots: index + 1
                    )
                    await server.applyReload(config: newConfig, mcpService: nil as (any MCPService)?)
                }
            }
            for _ in 0 ..< 20 {
                group.addTask {
                    let url = URL(string: "http://127.0.0.1:\(boundPort)/v1/settings")!
                    let (data, response) = try await URLSession.shared.data(from: url)
                    let status = try #require(response as? HTTPURLResponse)
                    #expect(status.statusCode == 200)
                    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        Issue.record("settings response was not valid JSON during concurrent reload")
                        return
                    }
                    let slots = try #require(obj["maxConcurrentInferenceSlots"] as? Int)
                    #expect((1 ... 20).contains(slots), "snapshot slot count \(slots) is from no single generation")
                }
            }
            try await group.waitForAll()
        }

        try await server.stop()
    }

    @Test("reload scope builds local service and providers once per reload")
    func reloadScopeBuildsOncePerReload() async throws {
        let initialConfig = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let diskConfigHolder = DiskConfigHolder(config: initialConfig)
        let counter = ReloadBuildCounter()
        let server = LLMServer(
            config: initialConfig,
            modelService: StubReloadModelService(tag: "initial"),
            modelServiceFactory: { config in
                await scopedBundle(for: config, counter: counter).service
            },
            localModelListerFactory: { config in
                let gen = await scopedBundle(for: config, counter: counter).generation
                return { [ModelInfo(id: "local-\(gen)", name: "Local \(gen)", path: "", sizeBytes: 0)] }
            },
            diagnosticModelListerFactory: { config in
                let gen = await scopedBundle(for: config, counter: counter).generation
                return { [ModelInfo(id: "diag-\(gen)", name: "Diag \(gen)", path: "", sizeBytes: 0)] }
            },
            remoteModelListerFactory: { config in
                let gen = await scopedBundle(for: config, counter: counter).providers["p"] ?? -1
                return { [ModelInfo(id: "remote-\(gen)", name: "Remote \(gen)", path: "", sizeBytes: 0)] }
            },
            remoteProviderListerFactory: { config in
                let providers = await scopedBundle(for: config, counter: counter).providers
                return { name in
                    guard let gen = providers[name] else { return [] }
                    return [ModelInfo(id: "provider-\(gen)", name: "Provider \(gen)", path: "", sizeBytes: 0)]
                }
            },
            remoteModelCounterFactory: { config in
                let gen = await scopedBundle(for: config, counter: counter).providers["p"] ?? -1
                return { gen }
            },
            persist: { _ in },
            diskLoader: { diskConfigHolder.load() }
        )
        let boundPort = try await server.start()

        _ = try await server.applyConfig(
            ServerConfig(port: boundPort, listenHost: "127.0.0.1", maxConcurrentInferenceSlots: 2)
        )
        #expect(await counter.localBuilds == 1)
        #expect(await counter.providerBuilds == 1)
        #expect(await counter.generations(for: 2) == [1, 1, 1, 1, 1, 1])
        #expect(await server.currentModelServiceTag == "gen-1")
        let localLister = try #require(await server.localModelLister)
        let diagLister = try #require(await server.diagnosticModelLister)
        let remoteLister = try #require(await server.remoteModelLister)
        let providerLister = try #require(await server.remoteProviderLister)
        let remoteCounter = try #require(await server.remoteModelCounter)
        #expect(await localLister().map(\.id) == ["local-1"])
        #expect(await diagLister().map(\.id) == ["diag-1"])
        #expect(await remoteLister().map(\.id) == ["remote-1"])
        #expect(await providerLister("p").map(\.id) == ["provider-1"])
        #expect(await remoteCounter() == 1)

        diskConfigHolder.update(
            ServerConfig(port: boundPort, listenHost: "127.0.0.1", maxConcurrentInferenceSlots: 3)
        )
        try await server.reloadFromDisk()
        #expect(await counter.localBuilds == 2)
        #expect(await counter.providerBuilds == 2)
        #expect(await counter.generations(for: 3) == [2, 2, 2, 2, 2, 2])
        #expect(await server.currentModelServiceTag == "gen-2")
        let reloadedCounter = try #require(await server.remoteModelCounter)
        #expect(await reloadedCounter() == 2)

        try await server.stop()
    }

    @Test("reloadFromDisk propagates diskLoader modelsDirectory override to active config and rebuilt deps")
    func reloadFromDiskPropagatesModelsDirectoryOverride() async throws {
        let initialConfig = ServerConfig(port: 0, modelsDirectory: "/initial-models", listenHost: "127.0.0.1")
        let diskConfig = ServerConfig(port: 0, modelsDirectory: "/override-models", listenHost: "127.0.0.1")
        let captured = DiskConfigHolder(config: initialConfig)
        let server = LLMServer(
            config: initialConfig,
            modelService: StubReloadModelService(tag: "initial"),
            modelServiceFactory: { config in
                captured.update(config)
                return StubReloadModelService(tag: "reloaded")
            },
            diskLoader: { diskConfig }
        )
        _ = try await server.start()

        try await server.reloadFromDisk()
        #expect(await server.currentConfig.modelsDirectory == "/override-models")
        #expect(captured.load()?.modelsDirectory == "/override-models")
        #expect(await server.currentModelServiceTag == "reloaded")

        try await server.stop()
    }

    @Test("concurrent reloads isolate reload scopes")
    func concurrentReloadsIsolateScopes() async throws {
        let initialConfig = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let counter = ReloadBuildCounter()
        let server = LLMServer(
            config: initialConfig,
            modelService: StubReloadModelService(tag: "initial"),
            modelServiceFactory: { config in
                await scopedBundle(for: config, counter: counter, delayNanoseconds: 20_000_000).service
            },
            localModelListerFactory: { config in
                let gen = await scopedBundle(for: config, counter: counter).generation
                return { [ModelInfo(id: "local-\(gen)", name: "Local \(gen)", path: "", sizeBytes: 0)] }
            },
            diagnosticModelListerFactory: { config in
                let gen = await scopedBundle(for: config, counter: counter).generation
                return { [ModelInfo(id: "diag-\(gen)", name: "Diag \(gen)", path: "", sizeBytes: 0)] }
            },
            remoteModelListerFactory: { config in
                let gen = await scopedBundle(for: config, counter: counter).providers["p"] ?? -1
                return { [ModelInfo(id: "remote-\(gen)", name: "Remote \(gen)", path: "", sizeBytes: 0)] }
            },
            remoteProviderListerFactory: { config in
                let providers = await scopedBundle(for: config, counter: counter).providers
                return { name in
                    guard let gen = providers[name] else { return [] }
                    return [ModelInfo(id: "provider-\(gen)", name: "Provider \(gen)", path: "", sizeBytes: 0)]
                }
            },
            remoteModelCounterFactory: { config in
                let gen = await scopedBundle(for: config, counter: counter).providers["p"] ?? -1
                return { gen }
            },
            persist: { _ in }
        )
        let boundPort = try await server.start()

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                _ = try await server.applyConfig(
                    ServerConfig(port: boundPort, listenHost: "127.0.0.1", maxConcurrentInferenceSlots: 11)
                )
            }
            group.addTask {
                _ = try await server.applyConfig(
                    ServerConfig(port: boundPort, listenHost: "127.0.0.1", maxConcurrentInferenceSlots: 22)
                )
            }
            try await group.waitForAll()
        }

        #expect(await counter.localBuilds == 2)
        #expect(await counter.providerBuilds == 2)
        let gens11 = await counter.generations(for: 11)
        let gens22 = await counter.generations(for: 22)
        #expect(gens11.count == 6)
        #expect(gens22.count == 6)
        #expect(Set(gens11).count == 1)
        #expect(Set(gens22).count == 1)
        #expect(gens11.first != gens22.first)

        try await server.stop()
    }
}

private final class DiskConfigHolder: @unchecked Sendable {
    private var config: ServerConfig
    private let lock = NSLock()

    init(config: ServerConfig) {
        self.config = config
    }

    func load() -> ServerConfig? {
        lock.lock()
        defer { lock.unlock() }
        return config
    }

    func update(_ newConfig: ServerConfig) {
        lock.lock()
        defer { lock.unlock() }
        config = newConfig
    }
}

private final class LockedCounter: @unchecked Sendable {
    private var value = 0
    private let lock = NSLock()

    func increment() {
        lock.lock()
        defer { lock.unlock() }
        value += 1
    }

    func read() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private func fetchMCPServerHealth(serverName: String, port: Int) async throws -> HTTPURLResponse {
    let url = URL(string: "http://127.0.0.1:\(port)/mcp/servers/\(serverName)/health")!
    let (_, response) = try await URLSession.shared.data(from: url)
    return try #require(response as? HTTPURLResponse)
}

private actor StubReloadModelService: ModelService, TaggedModelService {
    let tag: String
    init(tag: String = "default") {
        self.tag = tag
    }

    func listModels() async -> [ModelInfo] {
        []
    }

    func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        throw StubReloadError.notImplemented
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        throw StubReloadError.notImplemented
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws
        -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        throw StubReloadError.notImplemented
    }

    func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws
        -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        throw StubReloadError.notImplemented
    }

    func streamNormalizedEvents(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws
        -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    {
        throw StubReloadError.notImplemented
    }

    func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws
        -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    {
        throw StubReloadError.notImplemented
    }
}

private actor StubReloadMCPService: MCPService {
    private(set) var startCount = 0
    private(set) var stopCount = 0

    func status() async throws -> MCPStatusResponse {
        MCPStatusResponse(servers: [])
    }

    func serverStatus(name: String) async -> MCPServerSummary? {
        nil
    }

    func listTools() async throws -> MCPToolsResponse {
        MCPToolsResponse(servers: [], tools: [])
    }

    func searchTools(query: String, limit: Int, server: String?) async throws -> MCPToolSearchResponse {
        MCPToolSearchResponse(query: query, results: [])
    }

    func callTool(name _: String, arguments _: JSONValue?) async throws -> MCPCallResponse {
        MCPCallResponse(content: [], isError: false)
    }

    func startProxyServer() async throws {
        startCount += 1
    }

    func stopProxyServer() async {
        stopCount += 1
    }

    func handleProxyRequest(
        method _: String,
        path _: String,
        headers _: [String: String],
        body _: Data?
    ) async -> HTTPResponse? {
        nil
    }
}

private enum StubReloadError: Error { case notImplemented }

private actor ActorBool {
    private(set) var value = false
    func set(_ v: Bool) {
        value = v
    }
}

private struct TestReloadBundle: Sendable {
    let generation: Int
    let service: StubReloadModelService
    let providers: [String: Int]
}

private actor ReloadBuildCounter {
    private(set) var localBuilds = 0
    private(set) var providerBuilds = 0
    private var nextGeneration = 0
    private var records: [Int: [Int]] = [:]

    func buildBundle(slots: Int, delayNanoseconds: UInt64 = 0) async -> TestReloadBundle {
        nextGeneration += 1
        let generation = nextGeneration
        localBuilds += 1
        providerBuilds += 1
        if delayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: delayNanoseconds)
        }
        return TestReloadBundle(
            generation: generation,
            service: StubReloadModelService(tag: "gen-\(generation)"),
            providers: ["p": generation]
        )
    }

    func record(slots: Int, generation: Int) {
        records[slots, default: []].append(generation)
    }

    func generations(for slots: Int) -> [Int] {
        records[slots] ?? []
    }
}

private func scopedBundle(
    for config: ServerConfig,
    counter: ReloadBuildCounter,
    delayNanoseconds: UInt64 = 0
) async -> TestReloadBundle {
    let build: @Sendable () async -> TestReloadBundle = {
        await counter.buildBundle(slots: config.maxConcurrentInferenceSlots, delayNanoseconds: delayNanoseconds)
    }
    let bundle: TestReloadBundle = if let scope = LLMServerReloadContext.current {
        await scope.value(build: build)
    } else {
        await build()
    }
    await counter.record(slots: config.maxConcurrentInferenceSlots, generation: bundle.generation)
    return bundle
}
