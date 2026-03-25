import Testing
import NIOCore
import NIOHTTP1
import LLMServerModels
@testable import ServerCore

@Suite("RequestPolicy Tests")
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
}
