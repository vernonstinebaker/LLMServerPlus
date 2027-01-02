import LLMServerModels
import NIOCore
import NIOHTTP1
@testable import ServerCore
import Testing

struct RequestPolicyTests {
    @Test("CORS preflight reflects allowed origin and requested headers")
    func corsPreflightReflectsOrigin() {
        var head = HTTPRequestHead(version: .http1_1, method: .OPTIONS, uri: "/v1/models")
        head.headers.add(name: "Origin", value: "https://example.com")
        head.headers.add(name: "Access-Control-Request-Method", value: "POST")
        head.headers.add(name: "Access-Control-Request-Headers", value: "Authorization, Content-Type")

        let headers = RequestPolicy.corsHeaders(
            for: head,
            config: ServerConfig(allowedOrigins: ["https://example.com"]),
            isPreflight: true
        )

        let dictionary = Dictionary(uniqueKeysWithValues: headers)
        #expect(dictionary["Access-Control-Allow-Origin"] == "https://example.com")
        #expect(dictionary["Access-Control-Allow-Methods"] == "POST")
        #expect(dictionary["Access-Control-Allow-Headers"] == "Authorization, Content-Type")
    }

    @Test("CORS wildcard allows any origin")
    func corsWildcardAllowsAnyOrigin() {
        var head = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/v1/models")
        head.headers.add(name: "Origin", value: "https://any.site.com")

        let headers = RequestPolicy.corsHeaders(
            for: head,
            config: ServerConfig(allowedOrigins: ["*"])
        )

        let dictionary = Dictionary(uniqueKeysWithValues: headers)
        #expect(dictionary["Access-Control-Allow-Origin"] == "*")
    }

    @Test("CORS returns empty headers for non-listed origin")
    func corsRejectsNonListedOrigin() {
        var head = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/v1/models")
        head.headers.add(name: "Origin", value: "https://evil.com")

        let headers = RequestPolicy.corsHeaders(
            for: head,
            config: ServerConfig(allowedOrigins: ["https://example.com"])
        )

        #expect(headers.isEmpty)
    }

    @Test("auth public path bypasses token check")
    func authPublicPathBypassesTokenCheck() {
        let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/health")

        let error = RequestPolicy.authError(
            for: head,
            config: ServerConfig(authToken: "secret", trustLoopback: false),
            remoteAddress: nil
        )

        #expect(error == nil)
    }

    @Test("auth rejects invalid bearer token")
    func authRejectsInvalidBearerToken() {
        var head = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/v1/models")
        head.headers.add(name: "Authorization", value: "Bearer wrong")

        let error = RequestPolicy.authError(
            for: head,
            config: ServerConfig(authToken: "secret", trustLoopback: false),
            remoteAddress: nil
        )

        #expect(error?.contains("Invalid access key") == true)
    }

    @Test("auth accepts valid bearer token")
    func authAcceptsValidBearerToken() {
        var head = HTTPRequestHead(version: .http1_1, method: .POST, uri: "/v1/chat/completions")
        head.headers.add(name: "Authorization", value: "Bearer secret")

        let error = RequestPolicy.authError(
            for: head,
            config: ServerConfig(authToken: "secret", trustLoopback: false),
            remoteAddress: nil
        )

        #expect(error == nil)
    }

    @Test("auth allows loopback when trusted")
    func authAllowsTrustedLoopback() throws {
        let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/v1/models")
        let address = try SocketAddress(ipAddress: "127.0.0.1", port: 8080)

        let error = RequestPolicy.authError(
            for: head,
            config: ServerConfig(authToken: "secret", trustLoopback: true),
            remoteAddress: address
        )

        #expect(error == nil)
    }

    @Test("auth allows IPv6 loopback when trusted")
    func authAllowsIPv6LoopbackWhenTrusted() throws {
        let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/v1/models")
        let address = try SocketAddress(ipAddress: "::1", port: 8080)

        let error = RequestPolicy.authError(
            for: head,
            config: ServerConfig(authToken: "secret", trustLoopback: true),
            remoteAddress: address
        )

        #expect(error == nil)
    }

    @Test("auth does not trust non-loopback even with trustLoopback enabled")
    func authDoesNotTrustNonLoopback() throws {
        var head = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/v1/models")
        head.headers.add(name: "Authorization", value: "Bearer wrong")
        let address = try SocketAddress(ipAddress: "192.0.2.1", port: 8080)

        let error = RequestPolicy.authError(
            for: head,
            config: ServerConfig(authToken: "secret", trustLoopback: true),
            remoteAddress: address
        )

        #expect(error?.contains("Invalid access key") == true)
    }

    @Test("auth gates /metrics identically to /v1/models")
    func authGatesMetricsLikeModels() throws {
        let missing = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/metrics")
        let remoteAddress = try SocketAddress(ipAddress: "192.0.2.1", port: 8080)
        #expect(
            RequestPolicy.authError(
                for: missing,
                config: ServerConfig(authToken: "secret", trustLoopback: true),
                remoteAddress: remoteAddress
            )?.contains("Invalid access key") == true
        )

        var authorized = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/metrics")
        authorized.headers.add(name: "Authorization", value: "Bearer secret")
        #expect(
            RequestPolicy.authError(
                for: authorized,
                config: ServerConfig(authToken: "secret", trustLoopback: true),
                remoteAddress: remoteAddress
            ) == nil
        )

        let loopback = try SocketAddress(ipAddress: "127.0.0.1", port: 8080)
        #expect(
            RequestPolicy.authError(
                for: missing,
                config: ServerConfig(authToken: "secret", trustLoopback: true),
                remoteAddress: loopback
            ) == nil
        )

        #expect(
            RequestPolicy.authError(
                for: missing,
                config: ServerConfig(authToken: "secret", trustLoopback: false),
                remoteAddress: loopback
            )?.contains("Invalid access key") == true
        )
    }
}
