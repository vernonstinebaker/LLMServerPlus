import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOEmbedded
import NIOHTTP1
import Providers
@testable import ServerCore
import Testing

struct RequestHandlerTests {
    @Test("GET /v1/diagnostics/models uses diagnostic model lister")
    func diagnosticsModelsUsesDiagnosticLister() async throws {
        let localModel = ModelInfo(id: "local/model", name: "model", path: "/m", sizeBytes: 1)
        let remoteModel = ModelInfo(id: "remote/model", name: "remote", path: "", sizeBytes: 0)
        let router = ModelServiceRouter(
            localService: StubModelService(models: [localModel]),
            providers: ["openai": StubRemoteProvider(models: [remoteModel])]
        )
        let channel = try await makeChannel(
            modelService: router,
            localModelLister: { [localModel] },
            diagnosticModelLister: { [localModel] }
        )
        try await sendRequest(channel: channel, method: .GET, uri: "/v1/diagnostics/models")
        let body = try await pollBody(channel: channel)
        #expect(body.contains("local/model"))
        #expect(!body.contains("remote/model"))
    }

    @Test("health route responds 200 without rate limiter")
    func healthRouteResponds200() async throws {
        let channel = try await makeChannel()
        try await sendRequest(channel: channel, method: .GET, uri: "/health")
        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
    }

    @Test("GET /v1/diagnostics/cache dispatches and returns 200")
    func diagnosticsCacheRouteResponds200() async throws {
        let channel = try await makeChannel()
        try await sendRequest(channel: channel, method: .GET, uri: "/v1/diagnostics/cache")
        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
    }

    @Test("GET /v1/diagnostics/cache body contains hits field")
    func diagnosticsCacheBodyContainsHits() async throws {
        let channel = try await makeChannel()
        try await sendRequest(channel: channel, method: .GET, uri: "/v1/diagnostics/cache")
        let body = try await pollBody(channel: channel)
        #expect(body.contains("hits"))
    }

    @Test("GET /v1/diagnostics/cache body contains explicit session and prefix counters")
    func diagnosticsCacheBodyContainsExplicitCounters() async throws {
        let channel = try await makeChannel()
        try await sendRequest(channel: channel, method: .GET, uri: "/v1/diagnostics/cache")
        let body = try await pollBody(channel: channel)
        #expect(body.contains("sessionCacheHits"))
        #expect(body.contains("sessionCacheMisses"))
        #expect(body.contains("prefixCacheHits"))
        #expect(body.contains("prefixCacheMisses"))
    }

    @Test("GET /v1/diagnostics/distributed dispatches and returns 200")
    func diagnosticsDistributedRouteResponds200() async throws {
        let channel = try await makeChannel()
        try await sendRequest(channel: channel, method: .GET, uri: "/v1/diagnostics/distributed")
        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
    }

    @Test("GET /v1/diagnostics/distributed body contains effectiveMode")
    func diagnosticsDistributedBodyContainsEffectiveMode() async throws {
        let channel = try await makeChannel()
        try await sendRequest(channel: channel, method: .GET, uri: "/v1/diagnostics/distributed")
        let body = try await pollBody(channel: channel)
        #expect(body.contains("effectiveMode"))
        #expect(body.contains("local-only"))
    }

    @Test("GET /v1/diagnostics/runtime dispatches and returns stream mode")
    func diagnosticsRuntimeRouteResponds200() async throws {
        let channel = try await makeChannel()
        try await sendRequest(channel: channel, method: .GET, uri: "/v1/diagnostics/runtime")
        let status = try await pollStatus(channel: channel)
        let body = try await pollBody(channel: channel)
        #expect(status == .ok)
        #expect(body.contains("streamMode"))
        #expect(body.contains("scoped_new_stream"))
    }

    @Test("embeddings route forwards X-Request-Priority to model service")
    func embeddingsRouteForwardsRequestPriorityHeader() async throws {
        let modelService = StubModelService()
        let channel = try await makeChannel(modelService: modelService)
        let body = try JSONCoding.encode(OpenAIModels.EmbeddingRequest(
            model: "embed-model",
            input: .multiple(["a", "b"])
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/embeddings",
            headers: [("Content-Type", "application/json"), ("X-Request-Priority", "high")],
            body: body
        )

        let status = try await pollStatus(channel: channel)
        let responseBody = try await pollBody(channel: channel)
        #expect(status == .ok)
        #expect(await modelService.lastEmbeddingPriority == .high)
        #expect(responseBody.contains("embed-model"))
    }

    @Test("chat completions route forwards X-Request-Priority to model service")
    func chatCompletionsRouteForwardsRequestPriorityHeader() async throws {
        let modelService = StubModelService()
        let channel = try await makeChannel(modelService: modelService)
        let body = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("X-Request-Priority", "high")],
            body: body
        )

        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
        #expect(await modelService.lastPriority == .high)
    }

    @Test("anthropic route forwards X-Request-Priority to model service")
    func anthropicRouteForwardsRequestPriorityHeader() async throws {
        let modelService = StubModelService()
        let channel = try await makeChannel(modelService: modelService)
        let body = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 16,
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/messages",
            headers: [("Content-Type", "application/json"), ("X-Request-Priority", "low")],
            body: body
        )

        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
        #expect(await modelService.lastPriority == .low)
    }

    @Test("gemini route forwards X-Request-Priority to model service")
    func geminiRouteForwardsRequestPriorityHeader() async throws {
        let modelService = StubModelService()
        let channel = try await makeChannel(modelService: modelService)
        let body = try JSONCoding.encode(GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "hi")])]
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1beta/models/gemini-pro:generateContent",
            headers: [("Content-Type", "application/json"), ("X-Request-Priority", "high")],
            body: body
        )

        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
    }

    @Test("request with Content-Length above limit returns 413")
    func oversizedContentLengthReturns413() async throws {
        let config = ServerConfig(port: 8080, listenHost: "127.0.0.1", maxBodySizeBytes: 1024)
        let channel = try await makeChannel(config: config)
        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("Content-Length", "2048")]
        )
        let status = try await pollStatus(channel: channel)
        #expect(status == .payloadTooLarge)
    }

    @Test("accumulated body exceeding limit returns 413")
    func oversizedAccumulatedBodyReturns413() async throws {
        let config = ServerConfig(port: 8080, listenHost: "127.0.0.1", maxBodySizeBytes: 1024)
        let channel = try await makeChannel(config: config)
        let body = Data(repeating: 0x61, count: 2048)
        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json")],
            body: body
        )
        let status = try await pollStatus(channel: channel)
        #expect(status == .payloadTooLarge)
    }

    @Test("body within limit is accepted normally")
    func bodyWithinLimitIsAccepted() async throws {
        let config = ServerConfig(port: 8080, listenHost: "127.0.0.1", maxBodySizeBytes: 4096)
        let channel = try await makeChannel(config: config)
        let body = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))
        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("Content-Length", String(body.count))],
            body: body
        )
        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
    }

    @Test("body exactly at limit is accepted")
    func acceptsBodyExactlyAtLimit() async throws {
        let body = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))
        let config = ServerConfig(port: 8080, listenHost: "127.0.0.1", maxBodySizeBytes: body.count)
        let channel = try await makeChannel(config: config)
        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("Content-Length", String(body.count))],
            body: body
        )
        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
    }

    @Test("malformed Content-Length falls back to cumulative accounting")
    func malformedContentLengthFallsBackToCumulativeAccounting() async throws {
        let config = ServerConfig(port: 8080, listenHost: "127.0.0.1", maxBodySizeBytes: 4096)
        let channel = try await makeChannel(config: config)
        let body = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))
        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("Content-Length", "not-a-number")],
            body: body
        )
        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
    }

    @Test("rejected accumulated body does not dispatch to model service")
    func rejectedBodyDoesNotDispatchModelService() async throws {
        let config = ServerConfig(port: 8080, listenHost: "127.0.0.1", maxBodySizeBytes: 1024)
        let modelService = StubModelService()
        let channel = try await makeChannel(modelService: modelService, config: config)
        let body = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text(String(repeating: "x", count: 2048)))]
        ))
        #expect(body.count > 1024)
        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json")],
            body: body
        )
        let status = try await pollStatus(channel: channel)
        #expect(status == .payloadTooLarge)
        #expect(await modelService.lastPriority == nil)
    }

    @Test("connection closes after rejection and no further response is emitted")
    func connectionClosesAfterRejectedBody() async throws {
        let config = ServerConfig(port: 8080, listenHost: "127.0.0.1", maxBodySizeBytes: 1024)
        let channel = try await makeChannel(config: config)
        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("Content-Length", "2048")]
        )
        let status = try await pollStatus(channel: channel)
        #expect(status == .payloadTooLarge)
        try await channel.writeInbound(HTTPServerRequestPart.end(nil))
        let trailingStatus = try await pollStatus(channel: channel, timeoutMs: 100)
        #expect(trailingStatus == nil)
        #expect(!channel.isActive)
    }

    @Test("a fresh channel serves requests after another connection was rejected")
    func freshChannelServesAfterRejection() async throws {
        let config = ServerConfig(port: 8080, listenHost: "127.0.0.1", maxBodySizeBytes: 1024)
        let rejected = try await makeChannel(config: config)
        try await sendRequest(
            channel: rejected,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("Content-Length", "2048")]
        )
        #expect(try await pollStatus(channel: rejected) == .payloadTooLarge)

        let body = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))
        let fresh = try await makeChannel(config: config)
        try await sendRequest(
            channel: fresh,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("Content-Length", String(body.count))],
            body: body
        )
        #expect(try await pollStatus(channel: fresh) == .ok)
    }

    @Test("streaming disconnect records a cancelled outcome in the request log")
    func streamingDisconnectLogsCancelledOutcome() async throws {
        let logStore = RequestLogStore(logFileURL: nil)
        let modelService = SlowStreamingModelService()
        let channel = try await makeChannel(modelService: modelService, logStore: logStore)
        let body = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text("hi"))],
            stream: true
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("Accept", "text/event-stream")],
            body: body
        )
        try await Task.sleep(nanoseconds: 100_000_000)
        try await channel.close().get()

        let entry = try await waitForLoggedEntry(logStore)
        #expect(entry.statusCode == 499, "Expected a cancelled outcome, got \(entry.statusCode)")
        #expect(entry.finishReason == "cancelled")
        #expect(await modelService.cancelledStreamObserved, "Backend stream never saw termination")
        #expect(await modelService.activeSlotCount() == 0, "Slot must be released after disconnect")
    }

    @Test("streaming chat records finishReason for default and normalized streams")
    func streamingChatLogsFinishReason() async throws {
        let defaultLogStore = RequestLogStore(logFileURL: nil)
        let defaultService = FinishReasonStreamingModelService(
            chunkFinishReason: "length",
            normalizedEvents: []
        )
        let defaultChannel = try await makeChannel(modelService: defaultService, logStore: defaultLogStore)
        let defaultBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text("hi"))],
            stream: true
        ))
        try await sendRequest(
            channel: defaultChannel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("Accept", "text/event-stream")],
            body: defaultBody
        )
        let defaultEntry = try await waitForLoggedEntry(defaultLogStore)
        #expect(defaultEntry.finishReason == "length")

        let toolLogStore = RequestLogStore(logFileURL: nil)
        let toolService = FinishReasonStreamingModelService(
            chunkFinishReason: "stop",
            normalizedEvents: [
                .toolInvocation(name: "ping", argsJSON: "{}"),
                .usage(promptTokens: 10, completionTokens: 4),
                .finish(reason: "stop")
            ]
        )
        let toolChannel = try await makeChannel(modelService: toolService, logStore: toolLogStore)
        let toolBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text("hi"))],
            stream: true,
            includeReasoning: true
        ))
        try await sendRequest(
            channel: toolChannel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("Accept", "text/event-stream")],
            body: toolBody
        )
        let toolEntry = try await waitForLoggedEntry(toolLogStore)
        #expect(toolEntry.finishReason == "tool_calls")

        let normLenLogStore = RequestLogStore(logFileURL: nil)
        let normLenService = FinishReasonStreamingModelService(
            chunkFinishReason: "stop",
            normalizedEvents: [
                .content("cut"),
                .usage(promptTokens: 10, completionTokens: 4),
                .finish(reason: "length")
            ]
        )
        let normLenChannel = try await makeChannel(modelService: normLenService, logStore: normLenLogStore)
        try await sendRequest(
            channel: normLenChannel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("Accept", "text/event-stream")],
            body: toolBody
        )
        let normLenEntry = try await waitForLoggedEntry(normLenLogStore)
        #expect(normLenEntry.finishReason == "length")
    }

    @Test("non-streaming disconnect records a cancelled outcome in the request log")
    func nonStreamingDisconnectLogsCancelledOutcome() async throws {
        let logStore = RequestLogStore(logFileURL: nil)
        let modelService = BlockingChatModelService()
        let channel = try await makeChannel(modelService: modelService, logStore: logStore)
        let body = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json")],
            body: body
        )
        await modelService.waitUntilStarted()
        try await channel.close().get()

        let entry = try await waitForLoggedEntry(logStore)
        #expect(entry.statusCode == 499, "Expected a cancelled outcome, got \(entry.statusCode)")
        #expect(entry.finishReason == "cancelled")
        #expect(await modelService.cancelObserved, "Backend work never observed cancellation")
        #expect(await modelService.activeSlotCount() == 0, "Slot must be released after disconnect")
    }

    @Test("anthropic non-streaming disconnect records a cancelled outcome in the request log")
    func anthropicNonStreamingDisconnectLogsCancelledOutcome() async throws {
        let logStore = RequestLogStore(logFileURL: nil)
        let modelService = BlockingChatModelService()
        let channel = try await makeChannel(modelService: modelService, logStore: logStore)
        let body = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "test-model",
            maxTokens: 16,
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/messages",
            headers: [("Content-Type", "application/json")],
            body: body
        )
        await modelService.waitUntilStarted()
        try await channel.close().get()

        let entry = try await waitForLoggedEntry(logStore)
        #expect(entry.statusCode == 499, "Expected a cancelled outcome, got \(entry.statusCode)")
        #expect(entry.finishReason == "cancelled")
        #expect(await modelService.cancelObserved, "Backend work never observed cancellation")
        #expect(await modelService.activeSlotCount() == 0, "Slot must be released after disconnect")
    }

    @Test("anthropic streaming disconnect records a cancelled outcome in the request log")
    func anthropicStreamingDisconnectLogsCancelledOutcome() async throws {
        let logStore = RequestLogStore(logFileURL: nil)
        let modelService = SlowStreamingModelService()
        let channel = try await makeChannel(modelService: modelService, logStore: logStore)
        let body = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "test-model",
            maxTokens: 16,
            messages: [.init(role: "user", content: .text("hi"))],
            stream: true
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/messages",
            headers: [("Content-Type", "application/json"), ("Accept", "text/event-stream")],
            body: body
        )
        try await Task.sleep(nanoseconds: 100_000_000)
        try await channel.close().get()

        let entry = try await waitForLoggedEntry(logStore)
        #expect(entry.statusCode == 499, "Expected a cancelled outcome, got \(entry.statusCode)")
        #expect(entry.finishReason == "cancelled")
        #expect(await modelService.cancelledStreamObserved, "Backend stream never saw termination")
        #expect(await modelService.activeSlotCount() == 0, "Slot must be released after disconnect")
    }

    @Test("gemini non-streaming disconnect records a cancelled outcome in the request log")
    func geminiNonStreamingDisconnectLogsCancelledOutcome() async throws {
        let logStore = RequestLogStore(logFileURL: nil)
        let modelService = BlockingChatModelService()
        let channel = try await makeChannel(modelService: modelService, logStore: logStore)
        let body = try JSONCoding.encode(GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "hi")])]
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1beta/models/gemini-pro:generateContent",
            headers: [("Content-Type", "application/json")],
            body: body
        )
        await modelService.waitUntilStarted()
        try await channel.close().get()

        let entry = try await waitForLoggedEntry(logStore)
        #expect(entry.statusCode == 499, "Expected a cancelled outcome, got \(entry.statusCode)")
        #expect(entry.finishReason == "cancelled")
        #expect(await modelService.cancelObserved, "Backend work never observed cancellation")
        #expect(await modelService.activeSlotCount() == 0, "Slot must be released after disconnect")
    }

    @Test("gemini streaming disconnect records a cancelled outcome in the request log")
    func geminiStreamingDisconnectLogsCancelledOutcome() async throws {
        let logStore = RequestLogStore(logFileURL: nil)
        let modelService = SlowStreamingModelService()
        let channel = try await makeChannel(modelService: modelService, logStore: logStore)
        let body = try JSONCoding.encode(GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "hi")])]
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1beta/models/gemini-pro:streamGenerateContent",
            headers: [("Content-Type", "application/json"), ("Accept", "text/event-stream")],
            body: body
        )
        try await Task.sleep(nanoseconds: 100_000_000)
        try await channel.close().get()

        let entry = try await waitForLoggedEntry(logStore)
        #expect(entry.statusCode == 499, "Expected a cancelled outcome, got \(entry.statusCode)")
        #expect(entry.finishReason == "cancelled")
        #expect(await modelService.cancelledStreamObserved, "Backend stream never saw termination")
        #expect(await modelService.activeSlotCount() == 0, "Slot must be released after disconnect")
    }

    @Test("a large synthetic body is attributable from /v1/log without reading the prompt")
    func largeBodyAttributionFromLogEndpoint() async throws {
        let logStore = RequestLogStore(logFileURL: nil)
        let channel = try await makeChannel(modelService: StubModelService(), logStore: logStore)
        let prompt = String(repeating: "x", count: 200_000)
        let body = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text(prompt))]
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("User-Agent", "LLMChat/2.3")],
            body: body
        )
        _ = try await pollStatus(channel: channel)
        while try await (channel.readOutbound(as: HTTPServerResponsePart.self)) != nil {}
        _ = try await waitForLoggedEntry(logStore)

        try await sendRequest(channel: channel, method: .GET, uri: "/v1/log")
        let logBody = try await pollBody(channel: channel)

        #expect(logBody.contains("\"userAgent\":\"LLMChat/2.3\""))
        #expect(logBody.contains("\"bodyBytes\":\(body.count)"))
        #expect(logBody.contains("127.0.0.1"))
        #expect(logBody.contains("\"stream\":false"))
        #expect(!logBody.contains(String(repeating: "x", count: 64)), "prompt text leaked into the log")
    }

    private func waitForLoggedEntry(_ store: RequestLogStore) async throws -> RequestLogEntry {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            let entries = await store.allEntries()
            if let entry = entries.last {
                return entry
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw TestFailure("no request was logged")
    }

    @Test("channel inactive cancels in-flight streaming request promptly")
    func channelInactiveCancelsStreamingRequest() async throws {
        let modelService = SlowStreamingModelService()
        let channel = try await makeChannel(modelService: modelService)
        let body = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text("hi"))],
            stream: true
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("Accept", "text/event-stream")],
            body: body
        )

        try await Task.sleep(nanoseconds: 100_000_000)
        let activeBeforeClose = await modelService.activeRequestCount
        #expect(activeBeforeClose == 1, "Expected one active stream before disconnect")

        let closeStart = ContinuousClock.now
        try await channel.close().get()

        let deadline = ContinuousClock.now + .milliseconds(150)
        while ContinuousClock.now < deadline {
            let count = await modelService.activeRequestCount
            if count == 0 {
                break
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        let elapsed = ContinuousClock.now - closeStart
        let elapsedMs = Int(elapsed.components.seconds * 1000) +
            Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
        let activeAfterClose = await modelService.activeRequestCount
        #expect(
            activeAfterClose == 0,
            "Expected in-flight request to be cancelled on channel close (elapsed=\(elapsedMs)ms)"
        )
        #expect(elapsedMs < 250, "Cancellation should happen promptly, took \(elapsedMs)ms")
    }

    @Test("ChatRequestMetadata extracts model and stream without validating unrelated fields")
    func chatRequestMetadataDecodesLightly() throws {
        let streamPayload = Data(#"{"model":"test-model","stream":true,"messages":"ignored"}"#.utf8)
        let streamMeta = try JSONCoding.decode(ChatRequestMetadata.self, from: streamPayload)
        #expect(streamMeta.model == "test-model")
        #expect(streamMeta.stream == true)

        let nonStreamPayload = Data(#"{"model":"embed-model","input":["a","b"]}"#.utf8)
        let nonStreamMeta = try JSONCoding.decode(ChatRequestMetadata.self, from: nonStreamPayload)
        #expect(nonStreamMeta.model == "embed-model")
        #expect(nonStreamMeta.stream == false)
    }

    @Test("RequestHandler reads sliced and multi-chunk ByteBuffer body intact")
    func byteBufferConversionPreservesSlicedMultiChunkBody() async throws {
        let logStore = RequestLogStore(logFileURL: nil)
        let service = RecordingChatModelService()
        let channel = try await makeChannel(modelService: service, logStore: logStore)
        let body = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "slice-model",
            messages: [.init(role: "user", content: .text("hello-sliced-buffer"))]
        ))
        let split = body.count / 2
        var first = ByteBufferAllocator().buffer(capacity: split + 8)
        first.writeString("PREFIX__")
        first.moveReaderIndex(forwardBy: 8)
        first.writeBytes(body[..<split])

        var second = ByteBufferAllocator().buffer(capacity: body.count - split)
        second.writeBytes(body[split...])

        var head = HTTPRequestHead(version: .http1_1, method: .POST, uri: "/v1/chat/completions")
        head.headers.add(name: "Host", value: "localhost")
        head.headers.add(name: "Content-Type", value: "application/json")
        try await channel.writeInbound(HTTPServerRequestPart.head(head))
        try await channel.writeInbound(HTTPServerRequestPart.body(.init(buffer: first)))
        try await channel.writeInbound(HTTPServerRequestPart.body(.init(buffer: second)))
        try await channel.writeInbound(HTTPServerRequestPart.end(nil))

        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
        let received = try #require(await service.lastRequest)
        #expect(received.model == "slice-model")
        if case let .text(text) = received.messages.first?.content {
            #expect(text == "hello-sliced-buffer")
        } else {
            Issue.record("Expected sliced text message")
        }
        let entry = try await waitForLoggedEntry(logStore)
        #expect(entry.bodyBytes == body.count)
    }

    @Test("streaming modelNotFound logs 404 for anthropic and gemini routes")
    func streamingModelNotFoundLogs404() async throws {
        let anthropicLog = RequestLogStore(logFileURL: nil)
        let anthropicChannel = try await makeChannel(
            modelService: FailingStreamModelService(error: MLXServiceError.modelNotFound("missing-a")),
            logStore: anthropicLog
        )
        let anthropicBody = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "missing-a",
            maxTokens: 16,
            messages: [.init(role: "user", content: .text("hi"))],
            stream: true
        ))
        try await sendRequest(
            channel: anthropicChannel,
            method: .POST,
            uri: "/v1/messages",
            headers: [("Content-Type", "application/json")],
            body: anthropicBody
        )
        #expect(try await pollStatus(channel: anthropicChannel) == .notFound)
        #expect(try await waitForLoggedEntry(anthropicLog).statusCode == 404)

        let geminiLog = RequestLogStore(logFileURL: nil)
        let geminiChannel = try await makeChannel(
            modelService: FailingStreamModelService(error: MLXServiceError.modelNotFound("missing-g")),
            logStore: geminiLog
        )
        let geminiBody = try JSONCoding.encode(GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "hi")])]
        ))
        try await sendRequest(
            channel: geminiChannel,
            method: .POST,
            uri: "/v1beta/models/missing-g:streamGenerateContent",
            headers: [("Content-Type", "application/json")],
            body: geminiBody
        )
        #expect(try await pollStatus(channel: geminiChannel) == .notFound)
        #expect(try await waitForLoggedEntry(geminiLog).statusCode == 404)
    }
}

// MARK: - Helpers

private func makeChannel(
    modelService: (any ModelService)? = nil,
    localModelLister: (@Sendable () async -> [ModelInfo])? = nil,
    diagnosticModelLister: (@Sendable () async -> [ModelInfo])? = nil,
    config: ServerConfig? = nil,
    logStore: RequestLogStore? = nil
) async throws -> NIOAsyncTestingChannel {
    let resolved: any ModelService = modelService ?? StubModelService()
    let loop = NIOAsyncTestingEventLoop()
    let effectiveConfig = config ?? ServerConfig(port: 8080, listenHost: "127.0.0.1")
    let channel = try await NIOAsyncTestingChannel(loop: loop) { channel in
        let handler = RequestHandler(
            dependencies: RequestHandlerDependencies(
                modelService: resolved,
                config: effectiveConfig,
                logStore: logStore,
                localModelLister: localModelLister,
                diagnosticModelLister: diagnosticModelLister
            ),
            eventLoop: loop
        )
        try channel.pipeline.syncOperations.addHandler(handler)
    }
    let addr = try SocketAddress(ipAddress: "127.0.0.1", port: 8080)
    try await loop.executeInContext {
        channel.connect(to: addr, promise: nil)
    }
    return channel
}

private func sendRequest(
    channel: NIOAsyncTestingChannel,
    method: HTTPMethod,
    uri: String,
    headers: [(String, String)] = [],
    body: Data? = nil
) async throws {
    var head = HTTPRequestHead(version: .http1_1, method: method, uri: uri)
    head.headers.add(name: "Host", value: "localhost")
    for (name, value) in headers {
        head.headers.add(name: name, value: value)
    }
    try await channel.writeInbound(HTTPServerRequestPart.head(head))
    if let body {
        var buffer = ByteBufferAllocator().buffer(capacity: body.count)
        buffer.writeBytes(body)
        try await channel.writeInbound(HTTPServerRequestPart.body(.init(buffer: buffer)))
    }
    try await channel.writeInbound(HTTPServerRequestPart.end(nil))
}

private func pollStatus(channel: NIOAsyncTestingChannel, timeoutMs: Int = 1000) async throws -> HTTPResponseStatus? {
    let deadline = ContinuousClock.now + .milliseconds(timeoutMs)
    while ContinuousClock.now < deadline {
        try await Task.sleep(nanoseconds: 5_000_000)
        if let part = try await channel.readOutbound(as: HTTPServerResponsePart.self), case let .head(head) = part {
            return head.status
        }
    }
    return nil
}

private func pollBody(channel: NIOAsyncTestingChannel, timeoutMs: Int = 1000) async throws -> String {
    let deadline = ContinuousClock.now + .milliseconds(timeoutMs)
    while ContinuousClock.now < deadline {
        try await Task.sleep(nanoseconds: 5_000_000)
        while let part = try await channel.readOutbound(as: HTTPServerResponsePart.self) {
            if case let .body(body) = part {
                if case var .byteBuffer(buf) = body {
                    return buf.readString(length: buf.readableBytes) ?? ""
                }
            }
        }
    }
    return ""
}

private actor StubModelService: ModelService {
    private let models: [ModelInfo]
    private(set) var lastPriority: RequestPriority?
    private(set) var lastEmbeddingPriority: RequestPriority?

    init(models: [ModelInfo] = []) {
        self.models = models
    }

    func listModels() async -> [ModelInfo] {
        models
    }

    func createEmbeddings(
        request: OpenAIModels.EmbeddingRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.EmbeddingResponse {
        lastEmbeddingPriority = priority
        return OpenAIModels.EmbeddingResponse(
            data: request.input.values.indices.map { index in
                .init(embedding: [Float(index)], index: index)
            },
            model: request.model,
            usage: .init(
                promptTokens: request.input.values.count,
                completionTokens: 0,
                totalTokens: request.input.values.count
            )
        )
    }

    func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        lastPriority = priority
        return OpenAIModels.ChatCompletionResponse(
            id: "test-id",
            created: 0,
            model: request.model,
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("ok")),
                finishReason: "stop"
            )],
            usage: .init(promptTokens: 1, completionTokens: 1, totalTokens: 2)
        )
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        throw StubError.notImplemented
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        throw StubError.notImplemented
    }

    func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        throw StubError.notImplemented
    }

    func streamNormalizedEvents(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        throw StubError.notImplemented
    }

    func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        throw StubError.notImplemented
    }
}

private enum StubError: Error { case notImplemented }

private actor StubRemoteProvider: ProviderService {
    let models: [ModelInfo]

    init(models: [ModelInfo]) {
        self.models = models
    }

    func listModels() async throws -> [ModelInfo] {
        models
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        throw StubError.notImplemented
    }

    func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        throw StubError.notImplemented
    }
}

private actor SlowStreamingModelService: ModelService {
    private(set) var activeRequestCount: Int = 0
    private(set) var cancelledStreamObserved = false
    private var continuations: [UUID: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation] = [:]

    func listModels() async -> [ModelInfo] {
        []
    }

    func createEmbeddings(
        request: OpenAIModels.EmbeddingRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.EmbeddingResponse {
        OpenAIModels.EmbeddingResponse(
            data: [],
            model: request.model,
            usage: .init(promptTokens: 0, completionTokens: 0, totalTokens: 0)
        )
    }

    func queueStatusSnapshot() async -> QueueStatusSnapshot {
        QueueStatusSnapshot(queueDepth: 0, activeSlots: activeRequestCount, queueCapacity: 0, slotCapacity: 0)
    }

    func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        throw StubError.notImplemented
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        throw StubError.notImplemented
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        let id = UUID()
        return AsyncThrowingStream { continuation in
            Task {
                await self.startStream(id: id, continuation: continuation)
            }
        }
    }

    func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        try await streamChat(request: request, priority: .normal)
    }

    func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        throw StubError.notImplemented
    }

    func streamNormalizedEvents(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        throw StubError.notImplemented
    }

    private func startStream(
        id: UUID,
        continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation
    ) async {
        activeRequestCount += 1
        continuations[id] = continuation
        continuation.onTermination = { @Sendable reason in
            Task {
                if case .cancelled = reason {
                    await self.markCancelled()
                }
                await self.removeStream(id: id)
            }
        }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    private func markCancelled() {
        cancelledStreamObserved = true
    }

    private func removeStream(id: UUID) {
        continuations[id] = nil
        activeRequestCount = max(0, activeRequestCount - 1)
    }
}

private struct TestFailure: LocalizedError {
    let message: String
    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? {
        message
    }
}

private actor BlockingChatModelService: ModelService {
    private(set) var started = false
    private(set) var cancelObserved = false
    private var activeCount = 0
    private var waiter: CheckedContinuation<Void, Never>?

    func listModels() async -> [ModelInfo] {
        []
    }

    func createEmbeddings(
        request: OpenAIModels.EmbeddingRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.EmbeddingResponse {
        OpenAIModels.EmbeddingResponse(
            data: [],
            model: request.model,
            usage: .init(promptTokens: 0, completionTokens: 0, totalTokens: 0)
        )
    }

    func queueStatusSnapshot() async -> QueueStatusSnapshot {
        QueueStatusSnapshot(queueDepth: 0, activeSlots: activeCount, queueCapacity: 0, slotCapacity: 0)
    }

    func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        started = true
        activeCount += 1
        defer { activeCount -= 1 }
        waiter?.resume()
        waiter = nil
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        cancelObserved = true
        throw CancellationError()
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        try await completeChat(request: request, priority: .normal)
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        throw StubError.notImplemented
    }

    func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        throw StubError.notImplemented
    }

    func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        throw StubError.notImplemented
    }

    func streamNormalizedEvents(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        throw StubError.notImplemented
    }

    func waitUntilStarted() async {
        if started {
            return
        }
        await withCheckedContinuation { continuation in
            waiter = continuation
        }
    }
}

private actor FinishReasonStreamingModelService: ModelService {
    let chunkFinishReason: String
    let normalizedEvents: [NormalizedStreamEvent]

    init(chunkFinishReason: String, normalizedEvents: [NormalizedStreamEvent]) {
        self.chunkFinishReason = chunkFinishReason
        self.normalizedEvents = normalizedEvents
    }

    func listModels() async -> [ModelInfo] { [] }

    func createEmbeddings(
        request: OpenAIModels.EmbeddingRequest,
        priority _: RequestPriority
    ) async throws -> OpenAIModels.EmbeddingResponse {
        OpenAIModels.EmbeddingResponse(
            data: [],
            model: request.model,
            usage: .init(promptTokens: 0, completionTokens: 0, totalTokens: 0)
        )
    }

    func completeChat(
        request _: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        throw StubError.notImplemented
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        try await completeChat(request: request, priority: .normal)
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        let reason = chunkFinishReason
        let model = request.model
        return AsyncThrowingStream { continuation in
            continuation.yield(OpenAIModels.ChatCompletionChunk(
                id: "chunk-1",
                created: 0,
                model: model,
                choices: [.init(index: 0, delta: .init(content: "hi"), finishReason: reason)],
                usage: .init(promptTokens: 5, completionTokens: 4, totalTokens: 9)
            ))
            continuation.finish()
        }
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        try await streamChat(request: request, priority: .normal)
    }

    func streamNormalizedEvents(
        request _: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        let events = normalizedEvents
        return AsyncThrowingStream { continuation in
            for event in events {
                continuation.yield(event)
            }
            continuation.finish()
        }
    }

    func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        try await streamNormalizedEvents(request: request, priority: .normal)
    }
}

private actor RecordingChatModelService: ModelService {
    private(set) var lastRequest: OpenAIModels.ChatCompletionRequest?

    func listModels() async -> [ModelInfo] { [] }

    func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        lastRequest = request
        return OpenAIModels.ChatCompletionResponse(
            id: "rec-1",
            created: 0,
            model: request.model,
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("ok")),
                finishReason: "stop"
            )],
            usage: .init(promptTokens: 2, completionTokens: 1, totalTokens: 3)
        )
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        try await completeChat(request: request, priority: .normal)
    }

    func streamChat(
        request _: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        throw StubError.notImplemented
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        try await streamChat(request: request, priority: .normal)
    }
}

private actor FailingStreamModelService: ModelService {
    let error: any Error

    init(error: any Error) {
        self.error = error
    }

    func listModels() async -> [ModelInfo] { [] }

    func completeChat(
        request _: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        throw error
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        throw error
    }

    func streamChat(
        request _: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        throw error
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        throw error
    }
}
