import Foundation
import Inference
import LLMServerModels
import Providers
import ServerCore

@main
enum Entry {
    static func main() async {
        await CLICommandRunner.run()
    }
}

extension CLICommandRunner {
    struct EmbeddedServerHandle {
        let config: ServerConfig
        let server: LLMServer
    }

    static func runServe(config: ServerConfig) async {
        do {
            let handle = try await startEmbeddedServer(config: config)
            print("LLMServerPlus running on http://localhost:\(handle.config.port)")
            print("Models directory: \(handle.config.modelsDirectory)")
            let reloadSource = installSIGHUPHandler(
                server: handle.server,
                initialPort: handle.config.port,
                initialHost: handle.config.listenHost
            )
            let (shutdownStream, shutdownContinuation) = AsyncStream<Int32>.makeStream()
            let termSources = installShutdownHandlers { sig in
                shutdownContinuation.yield(sig)
                shutdownContinuation.finish()
            }
            defer {
                termSources.forEach { $0.cancel() }
            }
            for await sig in shutdownStream {
                print("Received signal \(sig) — shutting down...")
                break
            }
            reloadSource.cancel()
            try? await handle.server.stop()
        } catch {
            print("Server error: \(error)")
        }
    }

    static func installSIGHUPHandler(
        server: LLMServer,
        initialPort: Int,
        initialHost: String
    ) -> any DispatchSourceSignal {
        signal(SIGHUP, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGHUP, queue: .global())
        source.setEventHandler {
            Task {
                print("Received SIGHUP — reloading config...")
                let newConfig = loadConfig(serveOptions: ServeConfigOptions(
                    port: initialPort,
                    expose: initialHost == "0.0.0.0"
                ))
                let appliedWiredLimitMB = await WiredMemoryIntegration.configureWiredLimit(
                    megabytes: newConfig.localWiredLimitMB
                )
                let providers = buildProviders(from: newConfig)
                let localService = makeLocalService(config: newConfig, appliedWiredLimitMB: appliedWiredLimitMB)
                let service: any ModelService = providers.isEmpty
                    ? localService
                    : ModelServiceRouter(localService: localService, providers: providers)
                await server.applyReload(
                    config: newConfig,
                    mcpService: buildMCPService(from: newConfig),
                    modelService: service,
                    remoteModelLister: buildRemoteLister(from: providers),
                    remoteModelCounter: buildRemoteModelCounter(from: providers)
                )
                print("Config reloaded.")
            }
        }
        source.resume()
        return source
    }

    static func installShutdownHandlers(
        onSignal: @escaping @Sendable (Int32) -> Void
    ) -> [any DispatchSourceSignal] {
        [SIGTERM, SIGINT].map { sig in
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .global())
            source.setEventHandler { onSignal(sig) }
            source.resume()
            return source
        }
    }

    static func startEmbeddedServer(config: ServerConfig) async throws -> EmbeddedServerHandle {
        let appliedWiredLimitMB = await WiredMemoryIntegration.configureWiredLimit(megabytes: config.localWiredLimitMB)
        let localService = makeLocalService(config: config, appliedWiredLimitMB: appliedWiredLimitMB)
        let providers = buildProviders(from: config)
        let remoteCache = RemoteModelListCache()
        let service: any ModelService = providers.isEmpty
            ? localService
            : ModelServiceRouter(localService: localService, providers: providers)
        let mcpService = buildMCPService(from: config)

        if !providers.isEmpty {
            print("Remote providers: \(providers.keys.sorted().joined(separator: ", "))")
        }
        if let mcpService {
            try? await mcpService.startProxyServer()
        }

        let server = makeEmbeddedServer(EmbeddedServerWiring(
            config: config,
            localService: localService,
            initialService: service,
            providers: providers,
            mcpService: mcpService,
            remoteCache: remoteCache
        ))
        let actualPort = try await server.start()
        return EmbeddedServerHandle(config: config.with(port: actualPort), server: server)
    }

    static func showStatus() async {
        let config = loadConfig()
        let host = config.localHost
        if await managementRequest(host: host, port: config.port, path: "/health", method: "GET") {
            print("Status: running")
            print("  Host: \(host)")
            print("  Port: \(config.port)")
        } else {
            print("Status: stopped")
        }
    }

    static func stopServer() async {
        let config = loadConfig()
        if await managementRequest(host: config.localHost, port: config.port, path: "/v1/shutdown", method: "POST") {
            print("Server stopped.")
        } else {
            print("Server is not running.")
        }
    }

    static func reloadServer() async {
        let config = loadConfig()
        if await managementRequest(host: config.localHost, port: config.port, path: "/v1/reload", method: "POST") {
            print("Config reloaded.")
        } else {
            print("Server is not running.")
        }
    }

    @discardableResult
    private static func managementRequest(host: String, port: Int, path: String, method: String) async -> Bool {
        guard let url = URL(string: "http://\(host):\(port)\(path)") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = method
        let config = loadConfig()
        if let token = config.authToken, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        guard let code = (response as? HTTPURLResponse)?.statusCode else { return false }
        return (200 ..< 300).contains(code)
    }
}
