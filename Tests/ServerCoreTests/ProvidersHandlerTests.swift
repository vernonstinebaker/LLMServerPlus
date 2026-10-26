import Foundation
import LLMServerModels
import Providers
@testable import ServerCore
import Testing

struct ProvidersHandlerTests {
    private static let stubbedUnreachable: @Sendable (RemoteProviderConfig) async -> ProviderHealthEntry = { p in
        ProviderHealthEntry(name: p.name, reachable: false, latencyMs: nil, lastError: "connection refused")
    }

    private static let stubbedReachable: @Sendable (RemoteProviderConfig) async -> ProviderHealthEntry = { p in
        ProviderHealthEntry(name: p.name, reachable: true, latencyMs: 42.0, lastError: nil)
    }

    @Test("GET providers returns empty array when no providers configured")
    func getProvidersEmpty() async {
        let config = ServerConfig(providers: [])
        let handler = ProvidersHandler(currentConfig: { config }, mutate: { _ in config })
        let (status, body) = await handler.handleGet()
        #expect(status.code == 200)
        #expect(body == "[]")
    }

    @Test("GET providers returns configured providers as JSON array")
    func getProvidersReturnsList() async {
        let provider = RemoteProviderConfig(name: "openai", baseURL: "https://api.openai.com")
        let config = ServerConfig(providers: [provider])
        let handler = ProvidersHandler(currentConfig: { config }, mutate: { _ in config })
        let (status, body) = await handler.handleGet()
        #expect(status.code == 200)
        #expect(body.contains("openai"))
        #expect(body.contains("api.openai.com"))
    }

    @Test("POST provider upserts by name and returns 200")
    func upsertProviderNew() async {
        let config = ServerConfig(providers: [])
        let spy = ConfigSpy()
        let handler = ProvidersHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        })
        let body = #"{"name":"openai","baseURL":"https://api.openai.com","enabled":true}"#
        let (status, _) = await handler.handleUpsert(body: body.data(using: .utf8))
        #expect(status.code == 200)
        let received = await spy.received
        #expect(received?.providers.count == 1)
        #expect(received?.providers.first?.name == "openai")
    }

    @Test("POST provider response never echoes the stored API key")
    func upsertProviderResponseRedactsKey() async {
        let config = ServerConfig(providers: [])
        let handler = ProvidersHandler(currentConfig: { config }, mutate: { new in new })
        let body = #"{"name":"openai","baseURL":"https://api.openai.com","apiKey":"sk-secret","enabled":true}"#
        let (status, response) = await handler.handleUpsert(body: body.data(using: .utf8))
        #expect(status.code == 200)
        #expect(!response.contains("sk-secret"))
        #expect(response.contains("\"hasInlineAPIKey\":true"))
    }

    @Test("POST provider replaces existing provider with same name")
    func upsertProviderReplaces() async {
        let existing = RemoteProviderConfig(name: "openai", baseURL: "https://old.openai.com")
        let config = ServerConfig(providers: [existing])
        let spy = ConfigSpy()
        let handler = ProvidersHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        })
        let body = #"{"name":"openai","baseURL":"https://api.openai.com","enabled":true}"#
        let (status, _) = await handler.handleUpsert(body: body.data(using: .utf8))
        #expect(status.code == 200)
        let received = await spy.received
        #expect(received?.providers.count == 1)
        #expect(received?.providers.first?.baseURL == "https://api.openai.com")
    }

    @Test("POST provider with nil body returns 400")
    func upsertProviderNilBodyReturns400() async {
        let config = ServerConfig()
        let handler = ProvidersHandler(currentConfig: { config }, mutate: { _ in config })
        let (status, _) = await handler.handleUpsert(body: nil)
        #expect(status.code == 400)
    }

    @Test("POST provider with invalid base URL returns 400 and persists nothing")
    func upsertProviderInvalidBaseURLReturns400() async {
        let config = ServerConfig()
        let spy = ConfigSpy()
        let handler = ProvidersHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        })
        let body = #"{"name":"bad","baseURL":"not a url","enabled":true}"#
        let (status, responseBody) = await handler.handleUpsert(body: body.data(using: .utf8))
        #expect(status.code == 400)
        #expect(responseBody.contains("not a valid URL"))
        let received = await spy.received
        #expect(received == nil)
    }

    @Test("POST provider with non-http scheme returns 400")
    func upsertProviderNonHTTPSchemeReturns400() async {
        let config = ServerConfig()
        let handler = ProvidersHandler(currentConfig: { config }, mutate: { _ in config })
        let body = #"{"name":"bad","baseURL":"ftp://files.example.com","enabled":true}"#
        let (status, responseBody) = await handler.handleUpsert(body: body.data(using: .utf8))
        #expect(status.code == 400)
        #expect(responseBody.contains("scheme"))
    }

    @Test("provider base URL validation accepts http and https hosts")
    func baseURLValidationAcceptsHTTPAndHTTPS() {
        #expect(RemoteProviderConfig.validateBaseURL("https://api.openai.com") == nil)
        #expect(RemoteProviderConfig.validateBaseURL("http://localhost:8080") == nil)
    }

    @Test("provider base URL validation rejects empty, malformed, and non-http values")
    func baseURLValidationRejectsInvalid() {
        #expect(RemoteProviderConfig.validateBaseURL("   ") != nil)
        #expect(RemoteProviderConfig.validateBaseURL("not a url") != nil)
        #expect(RemoteProviderConfig.validateBaseURL("ftp://files.example.com") != nil)
    }

    @Test("DELETE provider removes provider by name and returns 204")
    func deleteProviderReturns204() async {
        let provider = RemoteProviderConfig(name: "openai", baseURL: "https://api.openai.com")
        let config = ServerConfig(providers: [provider])
        let spy = ConfigSpy()
        let handler = ProvidersHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        })
        let (status, _) = await handler.handleDelete(name: "openai")
        #expect(status.code == 204)
        let received = await spy.received
        #expect(received?.providers.isEmpty == true)
    }

    @Test("DELETE nonexistent provider returns 404")
    func deleteNonexistentReturns404() async {
        let config = ServerConfig(providers: [])
        let handler = ProvidersHandler(currentConfig: { config }, mutate: { _ in config })
        let (status, _) = await handler.handleDelete(name: "ghost")
        #expect(status.code == 404)
    }

    @Test("GET providers/health returns health for all providers")
    func getAllProvidersHealth() async {
        let provider = RemoteProviderConfig(name: "openai", baseURL: "https://api.openai.com")
        let config = ServerConfig(providers: [provider])
        let handler = ProvidersHandler(currentConfig: { config }, mutate: { _ in config }, probe: Self.stubbedReachable)
        let (status, body) = await handler.handleAllHealth()
        #expect(status.code == 200)
        #expect(body.contains("openai"))
        #expect(body.contains("reachable"))
        #expect(body.contains("true"))
    }

    @Test("probeRequest uses GET with extended timeout for v1 providers")
    func probeRequestUsesGetAndTimeout() {
        let provider = RemoteProviderConfig(name: "openrouter", baseURL: "https://openrouter.ai/api/v1")
        let request = ProvidersHandler.probeRequest(for: provider)
        #expect(request?.url?.absoluteString == "https://openrouter.ai/api/v1/models")
        #expect(request?.httpMethod == "GET")
        #expect(request?.timeoutInterval == ProvidersHandler.probeTimeoutSeconds)
        #expect(request?.cachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
    }

    @Test("probeRequest does not duplicate v1 when base URL has trailing slash")
    func probeRequestNormalizesTrailingSlashV1BaseURL() {
        let provider = RemoteProviderConfig(name: "openrouter", baseURL: "https://openrouter.ai/api/v1/")
        let request = ProvidersHandler.probeRequest(for: provider)
        #expect(request?.url?.absoluteString == "https://openrouter.ai/api/v1/models")
    }

    @Test("probeRequest uses configured OpenAI-compatible base without inserting v1")
    func probeRequestUsesConfiguredOpenAICompatibleBase() {
        let provider = RemoteProviderConfig(
            name: "z.AI",
            baseURL: "https://api.z.ai/api/coding/paas/v4"
        )
        let request = ProvidersHandler.probeRequest(for: provider)
        #expect(request?.url?.absoluteString == "https://api.z.ai/api/coding/paas/v4/models")
        #expect(request?.url?.absoluteString != "https://api.z.ai/api/coding/paas/v4/v1/models")
        #expect(request?.httpMethod == "GET")

        let trailingSlash = RemoteProviderConfig(
            name: "z.AI",
            baseURL: "https://api.z.ai/api/coding/paas/v4/"
        )
        #expect(
            ProvidersHandler.probeRequest(for: trailingSlash)?.url?.absoluteString
                == "https://api.z.ai/api/coding/paas/v4/models"
        )
    }

    @Test(
        "OpenAI-compatible health probe URL matches listModels",
        arguments: [
            ("z.AI", "https://api.z.ai/api/coding/paas/v4"),
            ("z.AI", "https://api.z.ai/api/coding/paas/v4/"),
            ("DeepSeek", "https://api.deepseek.com"),
            ("Openrouter", "https://openrouter.ai/api/v1"),
            ("Openrouter", "https://openrouter.ai/api/v1/"),
            ("MiniMax", "https://api.minimaxi.com/v1")
        ]
    )
    func openAICompatibleProbeMatchesListModelsURL(name: String, baseURL: String) async throws {
        let listingURL = try await capturedListModelsURL(name: name, baseURL: baseURL)
        let probeURL = try #require(
            ProvidersHandler.probeRequest(
                for: RemoteProviderConfig(name: name, baseURL: baseURL)
            )?.url?.absoluteString
        )
        #expect(probeURL == listingURL)
    }

    @Test("probeSessionConfiguration limits health-check connection pressure")
    func probeSessionConfigurationLimitsConnectionPressure() {
        let configuration = ProvidersHandler.probeSessionConfiguration()
        #expect(configuration.timeoutIntervalForRequest == ProvidersHandler.probeTimeoutSeconds)
        #expect(configuration.timeoutIntervalForResource == ProvidersHandler.probeTimeoutSeconds)
        #expect(configuration.httpMaximumConnectionsPerHost == 1)
        #expect(configuration.waitsForConnectivity == false)
        #expect(configuration.requestCachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
    }

    @Test("probe request uses protocol-specific auth and endpoints")
    func probeRequestUsesProtocolSpecificAuth() throws {
        let anthropicProvider = RemoteProviderConfig(
            name: "anthropic-main",
            baseURL: "https://api.anthropic.com",
            apiKey: "ak-1"
        )
        let anthropicRequest = try #require(ProvidersHandler.probeRequest(for: anthropicProvider))
        #expect(anthropicRequest.url?.absoluteString == "https://api.anthropic.com/v1/models")
        #expect(anthropicRequest.value(forHTTPHeaderField: "x-api-key") == "ak-1")
        #expect(anthropicRequest.value(forHTTPHeaderField: "Authorization") == nil)

        let geminiProvider = RemoteProviderConfig(
            name: "gemini-flash",
            baseURL: "https://generativelanguage.googleapis.com",
            apiKey: "gk-1"
        )
        let geminiRequest = try #require(ProvidersHandler.probeRequest(for: geminiProvider))
        #expect(geminiRequest.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models?key=gk-1")

        let openAIProvider = RemoteProviderConfig(
            name: "custom-openai",
            baseURL: "https://relay.example.com/v1",
            apiKey: "ok-1"
        )
        let openAIRequest = try #require(ProvidersHandler.probeRequest(for: openAIProvider))
        #expect(openAIRequest.url?.absoluteString == "https://relay.example.com/v1/models")
        #expect(openAIRequest.value(forHTTPHeaderField: "Authorization") == "Bearer ok-1")
    }

    @Test("probe request forwards configured custom headers")
    func probeRequestForwardsCustomHeaders() throws {
        let provider = RemoteProviderConfig(
            name: "OpenCode Go",
            baseURL: "https://opencode.ai/inference/go/v1",
            apiKey: "oc_sk_test",
            headers: ["x-opencode-session": "llmserverplus"]
        )
        let request = try #require(ProvidersHandler.probeRequest(for: provider))
        #expect(request.value(forHTTPHeaderField: "x-opencode-session") == "llmserverplus")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer oc_sk_test")
    }

    @Test("probe classification marks only 2xx healthy with distinct errors")
    func probeClassificationDistinguishesFailures() {
        #expect(ProvidersHandler.classifyProbeResponse(statusCode: 200).reachable)
        #expect(ProvidersHandler.classifyProbeResponse(statusCode: 204).reachable)

        let (auth401Reachable, auth401Error) = ProvidersHandler.classifyProbeResponse(statusCode: 401)
        let (auth403Reachable, auth403Error) = ProvidersHandler.classifyProbeResponse(statusCode: 403)
        #expect(!auth401Reachable && auth401Error?.contains("authentication") == true)
        #expect(!auth403Reachable && auth403Error?.contains("authentication") == true)

        let (notFoundReachable, notFoundError) = ProvidersHandler.classifyProbeResponse(statusCode: 404)
        #expect(!notFoundReachable && notFoundError?.contains("404") == true)

        let (rateLimitedReachable, rateLimitedError) = ProvidersHandler.classifyProbeResponse(statusCode: 429)
        #expect(!rateLimitedReachable && rateLimitedError?.contains("rate limited") == true)

        let (serverErrorReachable, serverErrorError) = ProvidersHandler.classifyProbeResponse(statusCode: 503)
        #expect(!serverErrorReachable && serverErrorError?.contains("server error") == true)

        #expect(ProvidersHandler.classifyProbeResponse(statusCode: 302).reachable == false)
        #expect(ProvidersHandler.classifyProbeResponse(statusCode: 0).lastError?.contains("no HTTP") == true)
    }

    @Test("GET providers/openai/health returns health for single provider")
    func getSingleProviderHealth() async {
        let provider = RemoteProviderConfig(name: "openai", baseURL: "https://api.openai.com")
        let config = ServerConfig(providers: [provider])
        let handler = ProvidersHandler(currentConfig: { config }, mutate: { _ in config }, probe: Self.stubbedReachable)
        let (status, body) = await handler.handleHealth(name: "openai")
        #expect(status.code == 200)
        #expect(body.contains("openai"))
        #expect(body.contains("true"))
    }

    @Test("GET providers/ghost/health returns 404 for unknown provider")
    func getSingleProviderHealthNotFound() async {
        let config = ServerConfig(providers: [])
        let handler = ProvidersHandler(
            currentConfig: { config },
            mutate: { _ in config },
            probe: Self.stubbedUnreachable
        )
        let (status, _) = await handler.handleHealth(name: "ghost")
        #expect(status.code == 404)
    }

    @Test("failed server connection does not prevent other servers from attempting connection")
    func allHealthProbesRunConcurrently() async {
        let p1 = RemoteProviderConfig(name: "alpha", baseURL: "https://alpha.example.com")
        let p2 = RemoteProviderConfig(name: "beta", baseURL: "https://beta.example.com")
        let config = ServerConfig(providers: [p1, p2])
        let handler = ProvidersHandler(
            currentConfig: { config },
            mutate: { _ in config },
            probe: Self.stubbedUnreachable
        )
        let (status, body) = await handler.handleAllHealth()
        #expect(status.code == 200)
        #expect(body.contains("alpha"))
        #expect(body.contains("beta"))
    }

    @Test("unreachable provider health includes lastError in response")
    func unreachableHealthIncludesLastError() async {
        let provider = RemoteProviderConfig(name: "openai", baseURL: "https://api.openai.com")
        let config = ServerConfig(providers: [provider])
        let handler = ProvidersHandler(
            currentConfig: { config },
            mutate: { _ in config },
            probe: Self.stubbedUnreachable
        )
        let (status, body) = await handler.handleHealth(name: "openai")
        #expect(status.code == 200)
        #expect(body.contains("lastError"))
        #expect(body.contains("connection refused"))
    }

    @Test("reachable provider health has null lastError in response")
    func reachableHealthHasNullLastError() async {
        let provider = RemoteProviderConfig(name: "openai", baseURL: "https://api.openai.com")
        let config = ServerConfig(providers: [provider])
        let handler = ProvidersHandler(
            currentConfig: { config },
            mutate: { _ in config },
            probe: Self.stubbedReachable
        )
        let (status, body) = await handler.handleHealth(name: "openai")
        #expect(status.code == 200)
        #expect(body.contains("lastError"))
        let data = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
        #expect(data?["lastError"] is NSNull)
    }
}

private extension ProvidersHandlerTests {
    func capturedListModelsURL(name: String, baseURL: String) async throws -> String {
        let captured = CapturedURL()
        let transport = ListingURLCaptureTransport(captured: captured)
        let provider = OpenAIProvider(
            baseURL: baseURL,
            apiKey: "test-key",
            name: name,
            transport: transport,
            modelListTransport: transport
        )
        _ = try await provider.listModels()
        return try #require(await captured.get())
    }
}

private actor ConfigSpy {
    private(set) var received: ServerConfig?
    func record(_ config: ServerConfig) {
        received = config
    }
}

private actor CapturedURL {
    private var value: String?

    func set(_ value: String?) {
        self.value = value
    }

    func get() -> String? {
        value
    }
}

private struct ListingURLCaptureTransport: HTTPTransport {
    let captured: CapturedURL

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        await captured.set(request.url?.absoluteString)
        guard
            let url = request.url,
            let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            ) else
        {
            throw ProviderError.requestFailed("missing url")
        }
        let body = try JSONCoding.encode(OpenAIModels.ModelsResponse(data: []))
        return (body, response)
    }

    func byteStream(for _: URLRequest) async throws -> (AsyncThrowingStream<Data, Error>, URLResponse) {
        throw ProviderError.notImplemented
    }
}
