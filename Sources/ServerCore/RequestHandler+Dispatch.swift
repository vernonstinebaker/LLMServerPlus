import Foundation
import LLMServerModels
import NIOCore
import NIOHTTP1

extension RequestHandler {
    func dispatchRoute(
        _ route: Router.Route,
        request: RouteRequestContext,
        log: inout RequestLogContext
    ) async -> HTTPResponseOutcome {
        switch route {
        case let .system(systemRoute):
            return await handleSystem(systemRoute, uri: request.head.uri, log: &log)
        case let .diagnostics(diagnosticsRoute):
            return await handleDiagnostics(diagnosticsRoute, log: &log)
        case let .chat(chatRoute):
            log.isInference = true
            return await handleChat(chatRoute, request: request, log: &log)
        case let .settings(settingsRoute):
            return await handleSettings(settingsRoute, bodyData: request.bodyData, log: &log)
        case let .providers(providersRoute):
            return await handleProviders(providersRoute, bodyData: request.bodyData, log: &log)
        case let .models(modelsRoute):
            return await handleModels(modelsRoute, log: &log)
        case let .mcp(mcpRoute):
            return await handleMCP(mcpRoute, request: request, log: &log)
        case let .mcpServers(mcpServersRoute):
            return await handleMCPServers(mcpServersRoute, bodyData: request.bodyData, log: &log)
        case .notFound:
            log.status = .notFound
            return .json(status: .notFound, body: #"{"error":{"message":"Not found","type":"not_found"}}"#)
        }
    }

    private func handleSystem(
        _ route: Router.SystemRoute,
        uri: String,
        log: inout RequestLogContext
    ) async -> HTTPResponseOutcome {
        switch route {
        case .head:
            log.shouldLog = false
            return .empty(status: .ok)
        case .health:
            log.shouldLog = false
            let (status, body) = await metricsHandler.handleHealth()
            return .json(status: status, body: body)
        case .metrics:
            log.shouldLog = false
            let (status, body) = await metricsHandler.handleMetrics()
            return .text(status: status, contentType: MetricsHandler.prometheusContentType, body: body)
        case .log:
            log.shouldLog = false
            return await handleLogPage(uri: uri, store: logStore)
        case .logClear:
            log.shouldLog = false
            await logStore?.clear()
            return .json(status: .ok, body: #"{"cleared":true}"#)
        case .inferenceLog:
            log.shouldLog = false
            return await handleLogPage(uri: uri, store: inferenceLogStore)
        case .inferenceLogClear:
            log.shouldLog = false
            await inferenceLogStore?.clear()
            return .json(status: .ok, body: #"{"cleared":true}"#)
        case .shutdown:
            let (status, body) = await lifecycleHandler.handleShutdown()
            log.status = status
            return .shutdown(status: status, body: body)
        case .reload:
            let (status, body) = await lifecycleHandler.handleReload()
            log.status = status
            return .json(status: status, body: body)
        case .queueStatus:
            log.shouldLog = false
            return await .json(status: .ok, body: openAIHandler.handleQueueStatus())
        }
    }

    private func handleDiagnostics(
        _ route: Router.DiagnosticsRoute,
        log: inout RequestLogContext
    ) async -> HTTPResponseOutcome {
        log.shouldLog = false
        let (status, body): (HTTPResponseStatus, String) = switch route {
        case .cache: await diagnosticsHandler.handleCacheStats()
        case .runtime: await diagnosticsHandler.handleRuntimeDiagnostics()
        case .distributed: await diagnosticsHandler.handleDistributedDiagnostics()
        case .models: await diagnosticsHandler.handleModelsDiagnostics()
        case .memory: await diagnosticsHandler.handleMemoryDiagnostics()
        case .benchmarks: await diagnosticsHandler.handleBenchmarkDiagnostics()
        }
        log.status = status
        return .json(status: status, body: body)
    }

    private func handleSettings(
        _ route: Router.SettingsRoute,
        bodyData: Data?,
        log: inout RequestLogContext
    ) async -> HTTPResponseOutcome {
        let (status, body): (HTTPResponseStatus, String)
        switch route {
        case .get:
            log.shouldLog = false
            (status, body) = await settingsHandler.handleGet()
        case .put:
            (status, body) = await settingsHandler.handlePut(body: bodyData)
        case .patch:
            (status, body) = await settingsHandler.handlePatch(body: bodyData)
        }
        log.status = status
        return .json(status: status, body: body)
    }

    private func handleProviders(
        _ route: Router.ProvidersRoute,
        bodyData: Data?,
        log: inout RequestLogContext
    ) async -> HTTPResponseOutcome {
        let (status, body): (HTTPResponseStatus, String)
        switch route {
        case .list:
            log.shouldLog = false
            (status, body) = await providersHandler.handleGet()
        case .upsert:
            (status, body) = await providersHandler.handleUpsert(body: bodyData)
        case let .delete(name):
            (status, body) = await providersHandler.handleDelete(name: name)
        case .allHealth:
            log.shouldLog = false
            (status, body) = await providersHandler.handleAllHealth()
        case let .health(name):
            log.shouldLog = false
            (status, body) = await providersHandler.handleHealth(name: name)
        case let .models(name):
            log.shouldLog = false
            (status, body) = await modelsHandler.handleGetRemoteProvider(name: name)
        }
        log.status = status
        return .json(status: status, body: body)
    }

    private func handleModels(
        _ route: Router.ModelsRoute,
        log: inout RequestLogContext
    ) async -> HTTPResponseOutcome {
        log.shouldLog = false
        switch route {
        case .list:
            return await .json(status: .ok, body: openAIHandler.handleModels())
        case .health:
            let (status, body) = await modelsHandler.handleHealth()
            log.status = status
            return .json(status: status, body: body)
        case .local:
            let (status, body) = await modelsHandler.handleGetLocal()
            log.status = status
            return .json(status: status, body: body)
        case .localHealth:
            let (status, body) = await modelsHandler.handleLocalHealth()
            log.status = status
            return .json(status: status, body: body)
        case .remote:
            let (status, body) = await modelsHandler.handleGetRemote()
            log.status = status
            return .json(status: status, body: body)
        case .remoteHealth:
            let (status, body) = await modelsHandler.handleRemoteHealth()
            log.status = status
            return .json(status: status, body: body)
        case .unload:
            let (status, body) = await modelsHandler.handleUnload()
            log.status = status
            return .json(status: status, body: body)
        }
    }

    private func handleMCP(
        _ route: Router.MCPRoute,
        request: RouteRequestContext,
        log: inout RequestLogContext
    ) async -> HTTPResponseOutcome {
        log.shouldLog = false
        switch route {
        case .health:
            let (status, body) = mcpHandler.handleHealth()
            return .json(status: status, body: body)
        case .message:
            guard currentConfig().mcpEnabled else { return mcpDisabledOutcome(log: &log) }
            await MCPTransportAdapter.handleRequest(
                request: request,
                mcpService: mcpServiceProvider() ?? NullMCPService()
            )
            return .handled
        case .status, .tools, .toolsSearch, .call:
            guard currentConfig().mcpEnabled else { return mcpDisabledOutcome(log: &log) }
            let (code, json): (HTTPResponseStatus, String) = switch route {
            case .status:
                await mcpHandler.handleStatus()
            case .tools:
                await mcpHandler.handleListTools()
            case .toolsSearch:
                await mcpHandler.handleSearchTools(
                    queryItems: URLComponents(string: request.head.uri)?.queryItems ?? []
                )
            case .call:
                await mcpHandler.handleCallTool(body: request.bodyData)
            case .health, .message:
                (.ok, "{}")
            }
            log.status = code
            return .json(status: code, body: json)
        }
    }

    private func mcpDisabledOutcome(log: inout RequestLogContext) -> HTTPResponseOutcome {
        log.status = .notFound
        return .json(status: .notFound, body: #"{"error":"MCP disabled"}"#)
    }

    private func handleMCPServers(
        _ route: Router.MCPServersRoute,
        bodyData: Data?,
        log: inout RequestLogContext
    ) async -> HTTPResponseOutcome {
        let (status, body): (HTTPResponseStatus, String)
        switch route {
        case .get:
            log.shouldLog = false
            (status, body) = await mcpServersHandler.handleGet()
        case .upsert:
            (status, body) = await mcpServersHandler.handleUpsert(body: bodyData)
        case let .delete(name):
            (status, body) = await mcpServersHandler.handleDelete(name: name)
        case let .health(name):
            log.shouldLog = false
            (status, body) = await mcpServersHandler.handleServerHealth(name: name)
        }
        log.status = status
        return .json(status: status, body: body)
    }

    private func handleLogPage(uri: String, store: RequestLogStore?) async -> HTTPResponseOutcome {
        guard let query = Self.logPageRequest(from: uri) else {
            return .json(status: .badRequest, body: #"{"error":"Invalid log pagination query"}"#)
        }
        let response = await store?.page(limit: query.limit, before: query.cursor) ?? RequestLogResponse(entries: [])
        let json: String = if
            let data = try? JSONCoding.encode(response),
            let string = String(data: data, encoding: .utf8)
        {
            string
        } else {
            #"{"error":"Failed to encode log entries","entries":[]}"#
        }
        return .json(status: .ok, body: json)
    }

    private static func logPageRequest(from uri: String) -> (limit: Int, cursor: String?)? {
        guard let components = URLComponents(string: "http://localhost\(uri)") else { return nil }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value {
                query[item.name] = value
            }
        }
        let limit: Int
        if let rawLimit = query["limit"] {
            guard let parsedLimit = Int(rawLimit), (1 ... RequestLogStore.maximumPageSize).contains(parsedLimit) else {
                return nil
            }
            limit = parsedLimit
        } else {
            limit = RequestLogStore.defaultPageSize
        }
        return (limit: limit, cursor: query["cursor"])
    }
}
