import NIOCore
import NIOHTTP1

public enum Router {
    public enum SystemRoute: Equatable, Sendable {
        case head, health, metrics, log, logClear, inferenceLog, inferenceLogClear, shutdown, reload, queueStatus
    }

    public enum DiagnosticsRoute: Equatable, Sendable {
        case cache, runtime, distributed, models, memory, benchmarks
    }

    public enum ChatRoute: Equatable, Sendable {
        case embeddings
        case openAIChat
        case anthropicMessages
        case geminiGenerateContent(model: String)
        case geminiStreamGenerateContent(model: String)
    }

    public enum SettingsRoute: Equatable, Sendable {
        case get, put, patch
    }

    public enum ProvidersRoute: Equatable, Sendable {
        case list
        case upsert
        case delete(name: String)
        case allHealth
        case health(name: String)
        case models(name: String)
    }

    public enum ModelsRoute: Equatable, Sendable {
        case list, health, local, localHealth, remote, remoteHealth, unload
    }

    public enum MCPRoute: Equatable, Sendable {
        case message, health, status, tools, toolsSearch, call
    }

    public enum MCPServersRoute: Equatable, Sendable {
        case get
        case upsert
        case delete(name: String)
        case health(name: String)
    }

    public enum Route: Equatable, Sendable {
        case system(SystemRoute)
        case diagnostics(DiagnosticsRoute)
        case chat(ChatRoute)
        case settings(SettingsRoute)
        case providers(ProvidersRoute)
        case models(ModelsRoute)
        case mcp(MCPRoute)
        case mcpServers(MCPServersRoute)
        case notFound
    }

    private static let staticRoutes: [String: Route] = [
        "HEAD /": .system(.head),
        "HEAD /health": .system(.head),
        "GET /": .system(.health),
        "GET /health": .system(.health),
        "GET /metrics": .system(.metrics),
        "GET /log": .system(.log),
        "DELETE /log": .system(.logClear),
        "GET /log/inference": .system(.inferenceLog),
        "DELETE /log/inference": .system(.inferenceLogClear),
        "POST /shutdown": .system(.shutdown),
        "POST /reload": .system(.reload),
        "GET /queue/status": .system(.queueStatus),
        "GET /diagnostics/cache": .diagnostics(.cache),
        "GET /diagnostics/runtime": .diagnostics(.runtime),
        "GET /diagnostics/distributed": .diagnostics(.distributed),
        "GET /diagnostics/models": .diagnostics(.models),
        "GET /diagnostics/memory": .diagnostics(.memory),
        "GET /diagnostics/benchmarks": .diagnostics(.benchmarks),
        "GET /models": .models(.list),
        "GET /models/health": .models(.health),
        "GET /models/local": .models(.local),
        "GET /models/local/health": .models(.localHealth),
        "GET /models/remote": .models(.remote),
        "GET /models/remote/health": .models(.remoteHealth),
        "POST /models/unload": .models(.unload),
        "POST /embeddings": .chat(.embeddings),
        "POST /chat/completions": .chat(.openAIChat),
        "POST /messages": .chat(.anthropicMessages),
        "GET /mcp/health": .mcp(.health),
        "POST /mcp": .mcp(.message),
        "GET /mcp": .mcp(.message),
        "DELETE /mcp": .mcp(.message),
        "GET /mcp/status": .mcp(.status),
        "GET /mcp/tools": .mcp(.tools),
        "GET /mcp/tools/search": .mcp(.toolsSearch),
        "POST /mcp/call": .mcp(.call),
        "GET /mcp/servers": .mcpServers(.get),
        "POST /mcp/servers": .mcpServers(.upsert),
        "GET /settings": .settings(.get),
        "PUT /settings": .settings(.put),
        "PATCH /settings": .settings(.patch),
        "GET /providers": .providers(.list),
        "POST /providers": .providers(.upsert),
        "GET /providers/health": .providers(.allHealth)
    ]

    public static func normalize(_ uri: String) -> String {
        let pathOnly = uri.firstIndex(of: "?").map { String(uri[..<$0]) } ?? uri
        for prefix in ["/v1beta", "/v1/api", "/api", "/v1"] {
            if let stripped = stripPrefix(prefix, from: pathOnly) {
                return stripped
            }
        }
        return pathOnly
    }

    public static func route(method: HTTPMethod, path: String) -> Route {
        if let matched = staticRoutes["\(method.rawValue) \(path)"] {
            return matched
        }
        return dynamicRoute(method: method, path: path)
    }

    private static func dynamicRoute(method: HTTPMethod, path: String) -> Route {
        switch method {
        case .POST:
            if let model = extractGeminiModel(path, suffix: ":generateContent") {
                return .chat(.geminiGenerateContent(model: model))
            }
            if let model = extractGeminiModel(path, suffix: ":streamGenerateContent") {
                return .chat(.geminiStreamGenerateContent(model: model))
            }
            return .notFound
        case .DELETE:
            if let name = extractSegment(path, under: "/providers/") {
                return .providers(.delete(name: name))
            }
            if let name = extractSegment(path, under: "/mcp/servers/") {
                return .mcpServers(.delete(name: name))
            }
            return .notFound
        case .GET:
            return dynamicGetRoute(path: path)
        default:
            return .notFound
        }
    }

    private static func dynamicGetRoute(path: String) -> Route {
        if let name = extractSegment(path, under: "/providers/", suffix: "/models") {
            return .providers(.models(name: name))
        }
        if let name = extractSegment(path, under: "/providers/", suffix: "/health") {
            return .providers(.health(name: name))
        }
        if let name = extractSegment(path, under: "/providers/") {
            return .providers(.health(name: name))
        }
        if let name = extractSegment(path, under: "/mcp/servers/", suffix: "/health") {
            return .mcpServers(.health(name: name))
        }
        return .notFound
    }

    static func extractSegment(_ path: String, under prefix: String, suffix: String? = nil) -> String? {
        guard path.hasPrefix(prefix) else { return nil }
        let afterPrefix = String(path.dropFirst(prefix.count))
        let rawSegment: String
        if let suffix {
            guard afterPrefix.hasSuffix(suffix) else { return nil }
            rawSegment = String(afterPrefix.dropLast(suffix.count))
        } else {
            rawSegment = afterPrefix
        }
        guard !rawSegment.isEmpty, !rawSegment.contains("/") else { return nil }
        return rawSegment.removingPercentEncoding
    }

    static func extractGeminiModel(_ path: String, suffix: String) -> String? {
        guard path.hasPrefix("/models/"), path.hasSuffix(suffix) else { return nil }
        let start = path.index(path.startIndex, offsetBy: "/models/".count)
        let end = path.index(path.endIndex, offsetBy: -suffix.count)
        guard start < end else { return nil }
        let model = String(path[start ..< end])
        return model.isEmpty ? nil : model
    }

    private static func stripPrefix(_ prefix: String, from value: String) -> String? {
        if value == prefix {
            return "/"
        }
        if value.hasPrefix(prefix + "/") {
            let rest = String(value.dropFirst(prefix.count))
            return rest.isEmpty ? "/" : rest
        }
        return nil
    }
}
