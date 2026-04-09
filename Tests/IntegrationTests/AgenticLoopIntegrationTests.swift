import Foundation
import Inference
import LLMServerModels
import MCP
import ServerCore
import Testing

struct AgenticLoopIntegrationTests {
    @Test("non-streaming agentic loop executes tool and returns final answer via HTTP")
    func nonStreamingAgenticLoopEndToEnd() async throws {
        let mcp = AgenticLoopMCPService(tools: ["get_date"], result: "2026-04-09")
        let model = AgenticLoopModelService(responses: [
            .toolCall(name: "get_date", args: "{}"),
            .text("Today is 2026-04-09.")
        ])
        var config = ServerConfig(port: 0)
        config.mcpAutoExecute = true
        let server = LLMServer(config: config, modelService: model, mcpService: mcp)
        let port = try await server.start()
        defer { Task { try? await server.stop() } }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "stub-model",
            messages: [.init(role: "user", content: .text("What day is it?"))]
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(OpenAIModels.ChatCompletionResponse.self, from: data)

        #expect(http.statusCode == 200)
        if case let .text(text) = payload.choices.first?.message.content {
            #expect(text == "Today is 2026-04-09.")
        } else {
            Issue.record("Expected text response content")
        }
        #expect(await mcp.calledTools == ["get_date"])
    }

    @Test("non-streaming agentic loop records toolCalls in request log")
    func nonStreamingAgenticLoopLogsToolCalls() async throws {
        let mcp = AgenticLoopMCPService(tools: ["search"], result: "found")
        let model = AgenticLoopModelService(responses: [
            .toolCall(name: "search", args: "{}"),
            .text("Here are the results.")
        ])
        var config = ServerConfig(port: 0)
        config.mcpAutoExecute = true
        let server = LLMServer(config: config, modelService: model, mcpService: mcp)
        let port = try await server.start()
        defer { Task { try? await server.stop() } }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "stub-model",
            messages: [.init(role: "user", content: .text("Search for something"))]
        ))

        _ = try await URLSession.shared.data(for: request)

        let logRequest = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/log")))
        let (logData, _) = try await URLSession.shared.data(for: logRequest)
        let logResponse = try JSONCoding.decode(RequestLogResponse.self, from: logData)

        let chatEntry = logResponse.entries.first { $0.path.contains("chat") }
        #expect(chatEntry?.toolCalls == ["search"])
    }

    @Test("mcpAutoExecute disabled uses direct model service without tool loop")
    func mcpAutoExecuteDisabledSkipsLoop() async throws {
        let mcp = AgenticLoopMCPService(tools: ["search"], result: "found")
        let model = AgenticLoopModelService(responses: [.text("direct answer")])
        var config = ServerConfig(port: 0)
        config.mcpAutoExecute = false
        let server = LLMServer(config: config, modelService: model, mcpService: mcp)
        let port = try await server.start()
        defer { Task { try? await server.stop() } }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "stub-model",
            messages: [.init(role: "user", content: .text("Hello"))]
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(OpenAIModels.ChatCompletionResponse.self, from: data)

        #expect(http.statusCode == 200)
        if case let .text(text) = payload.choices.first?.message.content {
            #expect(text == "direct answer")
        }
        #expect(await mcp.calledTools.isEmpty)
    }
}

// MARK: - Test Doubles

private final actor AgenticLoopMCPService: MCPService {
    private let registeredTools: [String]
    private let toolResult: String
    private(set) var calledTools: [String] = []

    init(tools: [String], result: String) {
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
            .init(name: $0, description: "test tool", inputSchema: .object(["type": .string("object")]))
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

private final class AgenticLoopModelService: ModelService, @unchecked Sendable {
    enum Response {
        case text(String)
        case toolCall(name: String, args: String)
    }

    private var responses: [Response]
    private var index = 0

    init(responses: [Response]) {
        self.responses = responses
    }

    func listModels() async -> [ModelInfo] {
        []
    }

    func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        let resp = responses[min(index, responses.count - 1)]
        index += 1
        return makeCompletion(from: resp, model: request.model)
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        try await completeChat(request: request, priority: .normal)
    }

    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws
        -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        try await streamChat(request: request, priority: .normal)
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        let resp = responses[min(index, responses.count - 1)]
        index += 1
        let completion = makeCompletion(from: resp, model: request.model)
        return AsyncThrowingStream { c in
            if let toolCalls = completion.choices.first?.message.toolCalls, !toolCalls.isEmpty {
                let chunk = OpenAIModels.ChatCompletionChunk(
                    id: completion.id, created: completion.created, model: completion.model,
                    choices: [.init(index: 0, delta: .init(toolCalls: toolCalls), finishReason: "tool_calls")]
                )
                c.yield(chunk)
            } else if let text = completion.choices.first?.message.content?.textValue {
                let chunk = OpenAIModels.ChatCompletionChunk(
                    id: completion.id, created: completion.created, model: completion.model,
                    choices: [.init(index: 0, delta: .init(content: text), finishReason: "stop")]
                )
                c.yield(chunk)
            }
            c.finish()
        }
    }

    private func makeCompletion(from resp: Response, model: String) -> OpenAIModels.ChatCompletionResponse {
        switch resp {
        case let .text(t):
            return OpenAIModels.ChatCompletionResponse(
                id: "stub", created: 0, model: model,
                choices: [.init(
                    index: 0,
                    message: .init(role: "assistant", content: .text(t)),
                    finishReason: "stop"
                )],
                usage: .init(promptTokens: 10, completionTokens: 5, totalTokens: 15)
            )
        case let .toolCall(name, args):
            let tool = OpenAIModels.ToolCall(id: "call_1", function: .init(name: name, arguments: args))
            return OpenAIModels.ChatCompletionResponse(
                id: "stub", created: 0, model: model,
                choices: [.init(
                    index: 0,
                    message: .init(role: "assistant", content: nil, toolCalls: [tool]),
                    finishReason: "tool_calls"
                )],
                usage: .init(promptTokens: 10, completionTokens: 5, totalTokens: 15)
            )
        }
    }
}

private extension OpenAIModels.MessageContent {
    var textValue: String? {
        switch self {
        case let .text(t): t
        case .parts: nil
        }
    }
}
