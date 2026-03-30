import Foundation
import NIOCore
import NIOHTTP1

public struct Router {
    public enum Route: Equatable {
        case health
        case head
        case models
        case chatCompletions
        case anthropicMessages
        case geminiGenerateContent(model: String)
        case geminiStreamGenerateContent(model: String)
        case mcpHealth
        case mcpStatus
        case mcpTools
        case mcpCall
        case notFound
    }

    public static func normalize(_ uri: String) -> String {
        let pathOnly: String
        if let queryIdx = uri.firstIndex(of: "?") {
            pathOnly = String(uri[uri.startIndex..<queryIdx])
        } else {
            pathOnly = uri
        }

        if let stripped = stripPrefix("/v1beta", from: pathOnly) { return stripped }
        if let stripped = stripPrefix("/v1/api", from: pathOnly) { return stripped }
        if let stripped = stripPrefix("/api", from: pathOnly) { return stripped }
        if let stripped = stripPrefix("/v1", from: pathOnly) { return stripped }
        return pathOnly
    }

    public static func route(method: HTTPMethod, path: String) -> Route {
        if method == .HEAD, path == "/" || path == "/health" {
            return .head
        }

        switch (method, path) {
        case (.GET, "/health"), (.GET, "/"):
            return .health
        case (.GET, "/models"):
            return .models
        case (.POST, "/chat/completions"):
            return .chatCompletions
        case (.POST, "/messages"):
            return .anthropicMessages
        case (.GET, "/mcp/health"):
            return .mcpHealth
        case (.GET, "/mcp/status"):
            return .mcpStatus
        case (.GET, "/mcp/tools"):
            return .mcpTools
        case (.POST, "/mcp/call"):
            return .mcpCall
        default:
            if method == .POST {
                if let model = extractGeminiModel(path, suffix: ":generateContent") {
                    return .geminiGenerateContent(model: model)
                }
                if let model = extractGeminiModel(path, suffix: ":streamGenerateContent") {
                    return .geminiStreamGenerateContent(model: model)
                }
            }
            return .notFound
        }
    }

    static func extractGeminiModel(_ path: String, suffix: String) -> String? {
        guard path.hasPrefix("/models/"), path.hasSuffix(suffix) else { return nil }
        let start = path.index(path.startIndex, offsetBy: "/models/".count)
        let end = path.index(path.endIndex, offsetBy: -suffix.count)
        guard start < end else { return nil }
        let model = String(path[start..<end])
        return model.isEmpty ? nil : model
    }

    private static func stripPrefix(_ prefix: String, from s: String) -> String? {
        if s == prefix { return "/" }
        if s.hasPrefix(prefix + "/") {
            let rest = String(s[s.index(s.startIndex, offsetBy: prefix.count)...])
            return rest.isEmpty ? "/" : rest
        }
        return nil
    }
}
