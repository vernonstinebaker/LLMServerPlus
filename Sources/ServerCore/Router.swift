import NIOCore
import NIOHTTP1

public enum Router {
    public enum Route: Equatable {
        case health
        case head
        case models
        case embeddings
        case chatCompletions
        case anthropicMessages
        case geminiGenerateContent(model: String)
        case geminiStreamGenerateContent(model: String)
        case v1MCPSse
        case v1MCPMessage
        case mcpHealth
        case mcpStatus
        case mcpTools
        case v1MCPToolsSearch
        case mcpCall
        case log
        case logClear
        case inferenceLog
        case inferenceLogClear
        case v1Shutdown
        case v1Reload
        case v1SettingsGet
        case v1SettingsPut
        case v1SettingsPatch
        case v1ProvidersGet
        case v1ProvidersUpsert
        case v1ProvidersDelete(name: String)
        case v1ProvidersHealth
        case v1ProviderHealth(name: String)
        case v1ProviderModelsGet(name: String)
        case v1ModelsHealth
        case v1ModelsLocalGet
        case v1ModelsLocalHealth
        case v1ModelsRemoteGet
        case v1ModelsRemoteHealth
        case v1ModelsUnload
        case v1MCPServersGet
        case v1MCPServersUpsert
        case v1MCPServersDelete(name: String)
        case v1MCPServerHealth(name: String)
        case v1QueueStatus
        case v1DiagnosticsCache
        case v1DiagnosticsRuntime
        case v1DiagnosticsDistributed
        case v1DiagnosticsModels
        case v1DiagnosticsMemory
        case v1DiagnosticsBenchmarks
        case notFound
    }

    public static func normalize(_ uri: String) -> String {
        let pathOnly: String = if let queryIdx = uri.firstIndex(of: "?") {
            String(uri[uri.startIndex ..< queryIdx])
        } else {
            uri
        }

        if let stripped = stripPrefix("/v1beta", from: pathOnly) {
            return stripped
        }
        if let stripped = stripPrefix("/v1/api", from: pathOnly) {
            return stripped
        }
        if let stripped = stripPrefix("/api", from: pathOnly) {
            return stripped
        }
        if let stripped = stripPrefix("/v1", from: pathOnly) {
            return stripped
        }
        return pathOnly
    }

    // swiftlint:disable:next cyclomatic_complexity
    public static func route(method: HTTPMethod, path: String) -> Route {
        if method == .HEAD, path == "/" || path == "/health" {
            return .head
        }

        switch (method, path) {
        case (.GET, "/health"), (.GET, "/"):
            return .health
        case (.GET, "/models"):
            return .models
        case (.POST, "/embeddings"):
            return .embeddings
        case (.GET, "/models/health"):
            return .v1ModelsHealth
        case (.GET, "/models/local"):
            return .v1ModelsLocalGet
        case (.GET, "/models/local/health"):
            return .v1ModelsLocalHealth
        case (.GET, "/models/remote"):
            return .v1ModelsRemoteGet
        case (.GET, "/models/remote/health"):
            return .v1ModelsRemoteHealth
        case (.POST, "/models/unload"):
            return .v1ModelsUnload
        case (.POST, "/chat/completions"):
            return .chatCompletions
        case (.POST, "/messages"):
            return .anthropicMessages
        case (.GET, "/mcp/health"):
            return .mcpHealth
        case (.GET, "/mcp/sse"):
            return .v1MCPSse
        case (.POST, "/mcp/messages"), (.GET, "/mcp/messages"), (.DELETE, "/mcp/messages"):
            return .v1MCPMessage
        case (.GET, "/mcp/status"):
            return .mcpStatus
        case (.GET, "/mcp/tools"):
            return .mcpTools
        case (.GET, "/mcp/tools/search"):
            return .v1MCPToolsSearch
        case (.POST, "/mcp/call"):
            return .mcpCall
        case (.GET, "/mcp/servers"):
            return .v1MCPServersGet
        case (.POST, "/mcp/servers"):
            return .v1MCPServersUpsert
        case (.GET, "/log"):
            return .log
        case (.DELETE, "/log"):
            return .logClear
        case (.GET, "/log/inference"):
            return .inferenceLog
        case (.DELETE, "/log/inference"):
            return .inferenceLogClear
        case (.POST, "/shutdown"):
            return .v1Shutdown
        case (.POST, "/reload"):
            return .v1Reload
        case (.GET, "/settings"):
            return .v1SettingsGet
        case (.PUT, "/settings"):
            return .v1SettingsPut
        case (.PATCH, "/settings"):
            return .v1SettingsPatch
        case (.GET, "/providers"):
            return .v1ProvidersGet
        case (.POST, "/providers"):
            return .v1ProvidersUpsert
        case (.GET, "/providers/health"):
            return .v1ProvidersHealth
        case (.GET, "/queue/status"):
            return .v1QueueStatus
        case (.GET, "/diagnostics/cache"):
            return .v1DiagnosticsCache
        case (.GET, "/diagnostics/runtime"):
            return .v1DiagnosticsRuntime
        case (.GET, "/diagnostics/distributed"):
            return .v1DiagnosticsDistributed
        case (.GET, "/diagnostics/models"):
            return .v1DiagnosticsModels
        case (.GET, "/diagnostics/memory"):
            return .v1DiagnosticsMemory
        case (.GET, "/diagnostics/benchmarks"):
            return .v1DiagnosticsBenchmarks
        default:
            if method == .POST {
                if let model = extractGeminiModel(path, suffix: ":generateContent") {
                    return .geminiGenerateContent(model: model)
                }
                if let model = extractGeminiModel(path, suffix: ":streamGenerateContent") {
                    return .geminiStreamGenerateContent(model: model)
                }
            }
            if method == .DELETE {
                if let name = extractSegment(path, under: "/providers/") {
                    return .v1ProvidersDelete(name: name)
                }
                if let name = extractSegment(path, under: "/mcp/servers/") {
                    return .v1MCPServersDelete(name: name)
                }
            }
            if method == .GET {
                if let name = extractSegment(path, under: "/providers/", suffix: "/models") {
                    return .v1ProviderModelsGet(name: name)
                }
                if let name = extractSegment(path, under: "/providers/", suffix: "/health") {
                    return .v1ProviderHealth(name: name)
                }
                if let name = extractSegment(path, under: "/providers/") {
                    return .v1ProviderHealth(name: name)
                }
                if let name = extractSegment(path, under: "/mcp/servers/", suffix: "/health") {
                    return .v1MCPServerHealth(name: name)
                }
            }
            return .notFound
        }
    }

    static func extractSegment(_ path: String, under prefix: String, suffix: String? = nil) -> String? {
        guard path.hasPrefix(prefix) else { return nil }
        let afterPrefix = String(path[path.index(path.startIndex, offsetBy: prefix.count)...])
        let segment: String
        if let suf = suffix {
            guard afterPrefix.hasSuffix(suf) else { return nil }
            let name = String(afterPrefix[afterPrefix.startIndex ..< afterPrefix.index(
                afterPrefix.endIndex,
                offsetBy: -suf.count
            )])
            guard !name.isEmpty, !name.contains("/") else { return nil }
            segment = name
        } else {
            guard !afterPrefix.isEmpty, !afterPrefix.contains("/") else { return nil }
            segment = afterPrefix
        }
        return segment.removingPercentEncoding
    }

    static func extractGeminiModel(_ path: String, suffix: String) -> String? {
        guard path.hasPrefix("/models/"), path.hasSuffix(suffix) else { return nil }
        let start = path.index(path.startIndex, offsetBy: "/models/".count)
        let end = path.index(path.endIndex, offsetBy: -suffix.count)
        guard start < end else { return nil }
        let model = String(path[start ..< end])
        return model.isEmpty ? nil : model
    }

    private static func stripPrefix(_ prefix: String, from s: String) -> String? {
        if s == prefix {
            return "/"
        }
        if s.hasPrefix(prefix + "/") {
            let rest = String(s[s.index(s.startIndex, offsetBy: prefix.count)...])
            return rest.isEmpty ? "/" : rest
        }
        return nil
    }
}
