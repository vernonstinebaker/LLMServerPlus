import Foundation
import NIOCore
import NIOHTTP1
import LLMServerModels

enum RequestPolicy {
    static func corsHeaders(for head: HTTPRequestHead, config: ServerConfig, isPreflight: Bool = false) -> [(String, String)] {
        guard !config.allowedOrigins.isEmpty else { return [] }
        let origin = head.headers.first(name: "Origin")
        var headers: [(String, String)] = []

        if config.allowedOrigins.contains("*") {
            headers.append(("Access-Control-Allow-Origin", "*"))
        } else if let origin, config.allowedOrigins.contains(origin) {
            headers.append(("Access-Control-Allow-Origin", origin))
            headers.append(("Vary", "Origin"))
        } else if origin != nil {
            return []
        }

        if isPreflight {
            let requestedMethod = head.headers.first(name: "Access-Control-Request-Method")
            headers.append(("Access-Control-Allow-Methods", requestedMethod ?? "GET, POST, OPTIONS, HEAD"))
            let requestedHeaders = head.headers.first(name: "Access-Control-Request-Headers")
            headers.append(("Access-Control-Allow-Headers", requestedHeaders ?? "Content-Type, Authorization"))
            headers.append(("Access-Control-Max-Age", "600"))
        }

        return headers
    }

    static func authError(for head: HTTPRequestHead, config: ServerConfig, remoteAddress: SocketAddress?) -> String? {
        guard let authToken = config.authToken else { return nil }
        let publicPaths: Set<String> = ["/", "/health"]
        let path = Router.normalize(head.uri)
        guard !publicPaths.contains(path) else { return nil }

        if config.trustLoopback, let remoteAddress, let ipAddress = remoteAddress.ipAddress {
            if ipAddress == "127.0.0.1" || ipAddress == "::1" {
                return nil
            }
        }

        let authHeader = head.headers.first(name: "Authorization") ?? ""
        let token = authHeader.hasPrefix("Bearer ") ? String(authHeader.dropFirst(7)) : ""
        if token != authToken {
            return #"{"error":{"message":"Invalid access key","type":"authentication_error"}}"#
        }

        return nil
    }
}
