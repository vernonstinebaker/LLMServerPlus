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
            return .notFound
        }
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
