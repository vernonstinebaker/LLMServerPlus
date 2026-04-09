import Foundation
import Inference
import LLMServerModels
import MCP
import ServerCore
import Testing

struct ToolExecutionLoopTests {
    // MARK: - Helpers

    private static func makeLoop(
        model: StubLoopModel,
        mcp: StubLoopMCPService = StubLoopMCPService(),
        maxIterations: Int = 5,
        maxCompletionTokens: Int = 8192
    ) -> ToolExecutionLoop {
        ToolExecutionLoop(
            modelService: model,
            mcpService: mcp,
            config: .init(maxIterations: maxIterations, maxCompletionTokensPerLoop: maxCompletionTokens)
        )
    }

    // MARK: - Non-streaming path

    @Test("run() returns direct text when model does not request tools")
    func runReturnsTextWithNoTools() async throws {
        let model = StubLoopModel(responses: [
            .text("Hello, world!")
        ])
        let loop = Self.makeLoop(model: model)
        let result = try await loop.run(request: makeRequest(), priority: .normal)
        #expect(result.response.choices.first?.message.content?.textValue == "Hello, world!")
        #expect(model.calledCount == 1)
    }

    @Test("run() executes tool call and loops back")
    func runExecutesToolAndLoops() async throws {
        let mcp = StubLoopMCPService(tools: ["date_today"], result: "2026-04-09")
        let model = StubLoopModel(responses: [
            .toolCall(name: "date_today", args: "{}"),
            .text("Today is 2026-04-09.")
        ])
        let loop = Self.makeLoop(model: model, mcp: mcp)
        let result = try await loop.run(request: makeRequest(), priority: .normal)
        #expect(result.response.choices.first?.message.content?.textValue == "Today is 2026-04-09.")
        #expect(model.calledCount == 2)
        #expect(await mcp.calledTools == ["date_today"])
    }

    @Test("run() stops at maxIterations and returns limit message")
    func runStopsAtMaxIterations() async throws {
        let mcp = StubLoopMCPService(tools: ["loop_forever"], result: "still going")
        let model = StubLoopModel(responses: Array(repeating: .toolCall(name: "loop_forever", args: "{}"), count: 10))
        let loop = Self.makeLoop(model: model, mcp: mcp, maxIterations: 3)
        let result = try await loop.run(request: makeRequest(), priority: .normal)
        let text = result.response.choices.first?.message.content?.textValue ?? ""
        #expect(text.contains("limit reached"))
        #expect(model.calledCount == 3)
    }

    @Test("run() circuit-breaks when token limit is exceeded")
    func runCircuitBreaksAtTokenLimit() async throws {
        let mcp = StubLoopMCPService(tools: ["expensive_tool"], result: "data")
        let model = StubLoopModel(responses: [
            .toolCallWithTokens(name: "expensive_tool", args: "{}", completionTokens: 5000),
            .toolCallWithTokens(name: "expensive_tool", args: "{}", completionTokens: 5000)
        ])
        let loop = Self.makeLoop(model: model, mcp: mcp, maxCompletionTokens: 8000)
        let result = try await loop.run(request: makeRequest(), priority: .normal)
        let reason = result.response.choices.first?.finishReason
        #expect(reason == "length")
        #expect(model.calledCount == 2)
    }

    @Test("run() token usage is accumulated across iterations")
    func runAccumulatesTokenUsage() async throws {
        let mcp = StubLoopMCPService(tools: ["search"], result: "result")
        let model = StubLoopModel(responses: [
            .toolCallWithTokens(name: "search", args: "{}", completionTokens: 100),
            .textWithTokens(text: "Final answer", promptTokens: 200, completionTokens: 50)
        ])
        let loop = Self.makeLoop(model: model, mcp: mcp)
        let result = try await loop.run(request: makeRequest(), priority: .normal)
        #expect(result.response.usage?.completionTokens == 150)
        #expect(result.response.usage?.promptTokens == 200)
    }

    @Test("run() reports toolsExecuted for each tool invocation")
    func runReportsToolsExecuted() async throws {
        let mcp = StubLoopMCPService(tools: ["search", "lookup"], result: "ok")
        let model = StubLoopModel(responses: [
            .toolCall(name: "search", args: "{}"),
            .toolCall(name: "lookup", args: "{}"),
            .text("done")
        ])
        let loop = Self.makeLoop(model: model, mcp: mcp)
        let result = try await loop.run(request: makeRequest(), priority: .normal)
        #expect(result.toolsExecuted == ["search", "lookup"])
    }

    @Test("run() returns empty toolsExecuted when no tools called")
    func runReturnsEmptyToolsExecutedWithNoTools() async throws {
        let model = StubLoopModel(responses: [.text("plain answer")])
        let loop = Self.makeLoop(model: model)
        let result = try await loop.run(request: makeRequest(), priority: .normal)
        #expect(result.toolsExecuted.isEmpty)
    }

    // MARK: - Streaming path

    @Test("stream() emits trace events when tool is called")
    func streamEmitsTraceChunks() async throws {
        let mcp = StubLoopMCPService(tools: ["lookup"], result: "found it")
        let model = StubLoopModel(responses: [
            .toolCall(name: "lookup", args: "{}"),
            .text("Based on the lookup: found it")
        ])
        let loop = Self.makeLoop(model: model, mcp: mcp)

        var traceTexts: [String] = []
        var contentChunks: [String] = []

        for try await event in loop.stream(request: makeRequest(), priority: .normal) {
            switch event {
            case let .trace(t): traceTexts.append(t)
            case let .chunk(c): contentChunks.append(c.choices.first?.delta.content ?? "")
            case .finalTokens, .finalResponse, .toolCalled: break
            }
        }

        #expect(traceTexts.contains { $0.contains("lookup") })
        #expect(traceTexts.contains { $0.contains("✅") })
    }

    @Test("stream() emits finalTokens event at the end")
    func streamEmitsFinalTokens() async throws {
        let model = StubLoopModel(responses: [
            .textWithTokens(text: "Hello", promptTokens: 10, completionTokens: 5)
        ])
        let loop = Self.makeLoop(model: model)

        var didGetFinalTokens = false
        for try await event in loop.stream(request: makeRequest(), priority: .normal) {
            if case .finalTokens = event { didGetFinalTokens = true }
        }
        #expect(didGetFinalTokens)
    }

    @Test("stream() emits toolCalled events for each tool invocation")
    func streamEmitsToolCalledEvents() async throws {
        let mcp = StubLoopMCPService(tools: ["find_files"], result: "file.txt")
        let model = StubLoopModel(responses: [
            .toolCall(name: "find_files", args: "{}"),
            .text("Found file.txt")
        ])
        let loop = Self.makeLoop(model: model, mcp: mcp)

        var toolCalledNames: [String] = []
        for try await event in loop.stream(request: makeRequest(), priority: .normal) {
            if case let .toolCalled(name) = event { toolCalledNames.append(name) }
        }
        #expect(toolCalledNames == ["find_files"])
    }

    // MARK: - Helpers

    private func makeRequest(model: String = "test-model") -> OpenAIModels.ChatCompletionRequest {
        OpenAIModels.ChatCompletionRequest(
            model: model,
            messages: [.init(role: "user", content: .text("help me"))]
        )
    }
}

// MARK: - Test doubles

private extension OpenAIModels.MessageContent {
    var textValue: String? {
        switch self {
        case let .text(t): t
        case .parts: nil
        }
    }
}

// MARK: - StubLoopMCPService

private final actor StubLoopMCPService: MCPService {
    private let registeredTools: [String]
    private let toolResult: String
    private(set) var calledTools: [String] = []

    init(tools: [String] = [], result: String = "ok") {
        registeredTools = tools
        toolResult = result
    }

    func startProxyServer() async throws {}
    func stopProxyServer() async {}
    func handleProxyRequest(
        method _: String,
        path _: String,
        headers _: [String: String],
        body _: Data?
    ) async -> HTTPResponse? {
        nil
    }

    func refreshServers(_: [MCPServerConfig]) async {}

    func status() async throws -> MCPStatusResponse {
        .init(servers: [])
    }

    func listTools() async throws -> MCPToolsResponse {
        .init(servers: [], tools: registeredTools.map {
            .init(name: $0, description: "stub tool", inputSchema: .object(["type": .string("object")]))
        })
    }

    func listToolsForServer(_: String) async throws -> MCPServerSummary {
        throw MCPServiceError.invalidConfiguration("stub")
    }

    func callTool(name: String, arguments _: JSONValue?) async throws -> MCPCallResponse {
        calledTools.append(name)
        return .init(content: [.init(type: "text", text: toolResult)], isError: false)
    }
}

// MARK: - StubLoopModel

private final class StubLoopModel: ModelService, @unchecked Sendable {
    enum Response {
        case text(String)
        case textWithTokens(text: String, promptTokens: Int, completionTokens: Int)
        case toolCall(name: String, args: String)
        case toolCallWithTokens(name: String, args: String, completionTokens: Int)
    }

    private var responses: [Response]
    private var index = 0
    private(set) var calledCount = 0

    init(responses: [Response]) {
        self.responses = responses
    }

    func listModels() async -> [ModelInfo] {
        []
    }

    func completeChat(request _: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        let resp = responses[min(index, responses.count - 1)]
        index += 1
        calledCount += 1
        return makeCompletion(from: resp)
    }

    func streamChat(request _: OpenAIModels.ChatCompletionRequest) async throws
        -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        let resp = responses[min(index, responses.count - 1)]
        index += 1
        calledCount += 1
        let completion = makeCompletion(from: resp)
        return AsyncThrowingStream { c in
            let choice = completion.choices.first
            if let toolCalls = choice?.message.toolCalls, !toolCalls.isEmpty {
                let delta = OpenAIModels.Delta(toolCalls: toolCalls)
                let chunk = OpenAIModels.ChatCompletionChunk(
                    id: completion.id, created: completion.created, model: completion.model,
                    choices: [.init(index: 0, delta: delta, finishReason: "tool_calls")],
                    usage: completion.usage
                )
                c.yield(chunk)
            } else if let text = choice?.message.content?.textValue {
                let delta = OpenAIModels.Delta(content: text)
                let chunk = OpenAIModels.ChatCompletionChunk(
                    id: completion.id, created: completion.created, model: completion.model,
                    choices: [.init(index: 0, delta: delta, finishReason: "stop")],
                    usage: completion.usage
                )
                c.yield(chunk)
            }
            c.finish()
        }
    }

    private func makeCompletion(from resp: Response) -> OpenAIModels.ChatCompletionResponse {
        switch resp {
        case let .text(t), let .textWithTokens(t, _, _):
            let (prompt, completion) = tokenCounts(resp)
            return OpenAIModels.ChatCompletionResponse(
                id: "stub", created: 0, model: "stub",
                choices: [.init(index: 0, message: .init(role: "assistant", content: .text(t)), finishReason: "stop")],
                usage: .init(promptTokens: prompt, completionTokens: completion, totalTokens: prompt + completion)
            )
        case let .toolCall(name, args), let .toolCallWithTokens(name, args, _):
            let (prompt, completion) = tokenCounts(resp)
            let tool = OpenAIModels.ToolCall(id: "call_1", function: .init(name: name, arguments: args))
            return OpenAIModels.ChatCompletionResponse(
                id: "stub", created: 0, model: "stub",
                choices: [.init(
                    index: 0,
                    message: .init(role: "assistant", content: nil, toolCalls: [tool]),
                    finishReason: "tool_calls"
                )],
                usage: .init(promptTokens: prompt, completionTokens: completion, totalTokens: prompt + completion)
            )
        }
    }

    private func tokenCounts(_ resp: Response) -> (Int, Int) {
        switch resp {
        case let .textWithTokens(_, p, c): (p, c)
        case let .toolCallWithTokens(_, _, c): (0, c)
        default: (0, 0)
        }
    }
}
