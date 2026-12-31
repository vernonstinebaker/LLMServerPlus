import Foundation
import LLMServerModels
import LLMServerUI
import Testing

@Suite("ServerAPIClient.mutateRemoteConfig", .serialized)
struct ServerAPIClientSettingsTests {
    private struct RecordedRequest: Sendable {
        let method: String
        let url: String
        let authorization: String?
        let body: Data?
    }

    private final class StubSettingsURLProtocol: URLProtocol, @unchecked Sendable {
        private static let lock = NSLock()
        nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (Int, Data))?
        nonisolated(unsafe) static var recorded: [RecordedRequest] = []

        static func reset() {
            lock.withLock {
                handler = nil
                recorded = []
            }
        }

        static func requests() -> [RecordedRequest] {
            lock.withLock { recorded }
        }

        override static func canInit(with _: URLRequest) -> Bool { true }
        override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let bodyData = request.httpBody ?? Self.readBodyStream(request.httpBodyStream)
            let entry = RecordedRequest(
                method: request.httpMethod ?? "",
                url: request.url?.absoluteString ?? "",
                authorization: request.value(forHTTPHeaderField: "Authorization"),
                body: bodyData
            )
            let callback = Self.lock.withLock {
                Self.recorded.append(entry)
                return Self.handler
            }
            do {
                guard let callback else { throw URLError(.unknown) }
                let (status, data) = try callback(request)
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: status,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"]
                )!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        override func stopLoading() {}

        private static func readBodyStream(_ stream: InputStream?) -> Data? {
            guard let stream else { return nil }
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                data.append(buffer, count: count)
            }
            return data
        }
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubSettingsURLProtocol.self]
        return URLSession(configuration: config)
    }

    private func installOKResponder(for config: ServerConfig) {
        StubSettingsURLProtocol.reset()
        StubSettingsURLProtocol.handler = { _ in
            let response = try JSONCoding.encode(SettingsDTO(from: config))
            return (200, response)
        }
    }

    @Test("port change sends PUT to previous target without PATCH when authToken is unchanged")
    func portChangeSkipsPatch() async throws {
        let target = ServerConfig(port: 5801, modelsDirectory: "/models", authToken: "old")
        let updated = ServerConfig(port: 5901, modelsDirectory: "/models", authToken: "old")
        installOKResponder(for: updated)

        let result = try await ServerAPIClient.mutateRemoteConfig(
            updated,
            target: target,
            session: makeSession()
        )
        let requests = StubSettingsURLProtocol.requests()
        #expect(requests.count == 1)
        #expect(requests[0].method == "PUT")
        #expect(requests[0].url == "http://127.0.0.1:5801/settings")
        #expect(requests[0].authorization == "Bearer old")
        #expect(result.port == 5901)
        #expect(result.authToken == "old")
    }

    @Test("rotating authToken sends PUT then PATCH using previous Bearer token")
    func rotatingAuthTokenSendsPatch() async throws {
        let target = ServerConfig(port: 5801, modelsDirectory: "/models", authToken: "old")
        let updated = ServerConfig(port: 5801, modelsDirectory: "/models", authToken: "new")
        installOKResponder(for: updated)

        let result = try await ServerAPIClient.mutateRemoteConfig(
            updated,
            target: target,
            session: makeSession()
        )
        let requests = StubSettingsURLProtocol.requests()
        #expect(requests.count == 2)
        #expect(requests[0].method == "PUT")
        #expect(requests[0].authorization == "Bearer old")
        #expect(requests[1].method == "PATCH")
        #expect(requests[1].authorization == "Bearer old")
        let patchJSON = try #require(requests[1].body.flatMap { String(data: $0, encoding: .utf8) })
        #expect(patchJSON == #"{"authToken":"new"}"#)
        #expect(result.authToken == "new")
    }

    @Test("clearing authToken sends PUT then PATCH with empty string")
    func clearingAuthTokenSendsEmptyPatch() async throws {
        let target = ServerConfig(port: 5801, modelsDirectory: "/models", authToken: "old")
        let updated = ServerConfig(port: 5801, modelsDirectory: "/models", authToken: nil)
        installOKResponder(for: updated)

        let result = try await ServerAPIClient.mutateRemoteConfig(
            updated,
            target: target,
            session: makeSession()
        )
        let requests = StubSettingsURLProtocol.requests()
        #expect(requests.count == 2)
        #expect(requests[0].method == "PUT")
        #expect(requests[0].authorization == "Bearer old")
        #expect(requests[1].method == "PATCH")
        #expect(requests[1].authorization == "Bearer old")
        let patchJSON = try #require(requests[1].body.flatMap { String(data: $0, encoding: .utf8) })
        #expect(patchJSON == #"{"authToken":""}"#)
        #expect(result.authToken == nil)
    }

    @Test("setting authToken from nil sends PUT then PATCH without Authorization header")
    func settingAuthTokenFromNilSendsPatch() async throws {
        let target = ServerConfig(port: 5801, modelsDirectory: "/models", authToken: nil)
        let updated = ServerConfig(port: 5801, modelsDirectory: "/models", authToken: "new")
        installOKResponder(for: updated)

        let result = try await ServerAPIClient.mutateRemoteConfig(
            updated,
            target: target,
            session: makeSession()
        )
        let requests = StubSettingsURLProtocol.requests()
        #expect(requests.count == 2)
        #expect(requests[0].method == "PUT")
        #expect(requests[0].authorization == nil)
        #expect(requests[1].method == "PATCH")
        #expect(requests[1].authorization == nil)
        let patchJSON = try #require(requests[1].body.flatMap { String(data: $0, encoding: .utf8) })
        #expect(patchJSON == #"{"authToken":"new"}"#)
        #expect(result.authToken == "new")
    }
}
