import Foundation
import Inference
import LLMServerModels

public struct ToolExecutionLoop: Sendable {
    public enum LoopEvent: Sendable {
        case trace(String)
        case chunk(OpenAIModels.ChatCompletionChunk)
        case finalResponse(OpenAIModels.ChatCompletionResponse)
        case finalTokens(prompt: Int, completion: Int)
        case toolCalled(String)
    }

    public struct LoopResult: Sendable {
        public let response: OpenAIModels.ChatCompletionResponse
        public let toolsExecuted: [String]
    }

    public struct Config: Sendable {
        public var maxIterations: Int
        public var maxCompletionTokensPerLoop: Int

        public init(maxIterations: Int = 5, maxCompletionTokensPerLoop: Int = 8192) {
            self.maxIterations = maxIterations
            self.maxCompletionTokensPerLoop = maxCompletionTokensPerLoop
        }
    }

    private let modelService: any ModelService
    private let mcpService: any MCPService
    private let config: Config

    public init(modelService: any ModelService, mcpService: any MCPService, config: Config = Config()) {
        self.modelService = modelService
        self.mcpService = mcpService
        self.config = config
    }

    public func run(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> LoopResult {
        let tools = try await buildToolDefinitions()
        var messages = request.messages
        var totalPromptTokens = 0
        var totalCompletionTokens = 0
        var executedTools: [String] = []

        for _ in 0 ..< config.maxIterations {
            let loopRequest = OpenAIModels.ChatCompletionRequest(
                model: request.model,
                messages: messages,
                sessionId: request.sessionId,
                maxTokens: request.maxTokens,
                temperature: request.temperature,
                topP: request.topP,
                stream: false,
                stop: request.stop,
                tools: tools.isEmpty ? nil : tools,
                toolChoice: tools.isEmpty ? nil : .auto,
                responseFormat: request.responseFormat,
                includeReasoning: request.includeReasoning
            )

            let response = try await modelService.completeChat(request: loopRequest, priority: priority)

            if let usage = response.usage {
                totalPromptTokens += usage.promptTokens
                totalCompletionTokens += usage.completionTokens
            }

            guard let choice = response.choices.first else { break }

            if totalCompletionTokens >= config.maxCompletionTokensPerLoop {
                return LoopResult(
                    response: makeResponse(
                        id: response.id,
                        model: response.model,
                        messages: messages,
                        text: choice.message.content?.textValue ?? "",
                        promptTokens: totalPromptTokens,
                        completionTokens: totalCompletionTokens,
                        finishReason: "length"
                    ),
                    toolsExecuted: executedTools
                )
            }

            guard let toolCalls = choice.message.toolCalls, !toolCalls.isEmpty else {
                return LoopResult(
                    response: OpenAIModels.ChatCompletionResponse(
                        id: response.id,
                        created: response.created,
                        model: response.model,
                        choices: response.choices,
                        usage: OpenAIModels.Usage(
                            promptTokens: totalPromptTokens,
                            completionTokens: totalCompletionTokens,
                            totalTokens: totalPromptTokens + totalCompletionTokens
                        )
                    ),
                    toolsExecuted: executedTools
                )
            }

            messages.append(choice.message)

            for call in toolCalls {
                executedTools.append(call.function.name)
                let resultText = await executeToolCall(call)
                messages.append(OpenAIModels.ChatMessage(
                    role: "tool",
                    content: .text(resultText),
                    toolCallId: call.id
                ))
            }
        }

        return LoopResult(
            response: makeResponse(
                id: "loop-exceeded",
                model: request.model,
                messages: messages,
                text: "Tool execution loop limit reached (\(config.maxIterations) iterations).",
                promptTokens: totalPromptTokens,
                completionTokens: totalCompletionTokens,
                finishReason: "stop"
            ),
            toolsExecuted: executedTools
        )
    }

    public func stream(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) -> AsyncThrowingStream<LoopEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let tools = try await buildToolDefinitions()
                    var messages = request.messages
                    var totalPromptTokens = 0
                    var totalCompletionTokens = 0

                    for iteration in 0 ..< config.maxIterations {
                        let loopRequest = OpenAIModels.ChatCompletionRequest(
                            model: request.model,
                            messages: messages,
                            sessionId: request.sessionId,
                            maxTokens: request.maxTokens,
                            temperature: request.temperature,
                            topP: request.topP,
                            stream: true,
                            stop: request.stop,
                            tools: tools.isEmpty ? nil : tools,
                            toolChoice: tools.isEmpty ? nil : .auto,
                            responseFormat: request.responseFormat,
                            includeReasoning: request.includeReasoning
                        )

                        var accumulatedText = ""
                        var accumulatedToolCalls: [OpenAIModels.ToolCall] = []
                        var lastChunkId = "loop-\(iteration)"
                        var lastModel = request.model
                        var lastCreated: Int64 = 0
                        var chunkPrompt: Int?
                        var chunkCompletion: Int?

                        let stream = try await modelService.streamChat(request: loopRequest, priority: priority)
                        for try await chunk in stream {
                            lastChunkId = chunk.id
                            lastModel = chunk.model
                            lastCreated = chunk.created
                            if let u = chunk.usage {
                                chunkPrompt = u.promptTokens
                                chunkCompletion = u.completionTokens
                            }
                            guard let choice = chunk.choices.first else {
                                continuation.yield(.chunk(chunk))
                                continue
                            }
                            if let calls = choice.delta.toolCalls {
                                accumulatedToolCalls.append(contentsOf: calls)
                            } else if choice.finishReason == nil {
                                accumulatedText += choice.delta.content ?? ""
                                continuation.yield(.chunk(chunk))
                            }
                        }

                        totalPromptTokens += chunkPrompt ?? 0
                        totalCompletionTokens += chunkCompletion ?? 0

                        if accumulatedToolCalls.isEmpty {
                            continuation.yield(.finalTokens(
                                prompt: totalPromptTokens,
                                completion: totalCompletionTokens
                            ))
                            continuation.finish()
                            return
                        }

                        if totalCompletionTokens >= config.maxCompletionTokensPerLoop {
                            continuation.yield(.finalTokens(
                                prompt: totalPromptTokens,
                                completion: totalCompletionTokens
                            ))
                            continuation.finish()
                            return
                        }

                        messages.append(OpenAIModels.ChatMessage(
                            role: "assistant",
                            content: accumulatedText.isEmpty ? nil : .text(accumulatedText),
                            toolCalls: accumulatedToolCalls
                        ))

                        for call in accumulatedToolCalls {
                            let traceName = call.function.name
                            continuation.yield(.trace("> 🛠️ **Calling:** `\(traceName)`…\n"))
                            continuation.yield(.toolCalled(traceName))
                            let resultText = await executeToolCall(call)
                            continuation.yield(.trace("> ✅ **Done**\n\n"))
                            messages.append(OpenAIModels.ChatMessage(
                                role: "tool",
                                content: .text(resultText),
                                toolCallId: call.id
                            ))
                        }

                        _ = lastChunkId
                        _ = lastModel
                        _ = lastCreated
                    }

                    continuation.yield(.finalTokens(prompt: totalPromptTokens, completion: totalCompletionTokens))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    private func buildToolDefinitions() async throws -> [OpenAIModels.ToolDefinition] {
        let toolsResponse = try await mcpService.listTools()
        return toolsResponse.tools.map { descriptor in
            OpenAIModels.ToolDefinition(
                function: OpenAIModels.FunctionDef(
                    name: descriptor.name,
                    description: descriptor.description,
                    parameters: descriptor.inputSchema
                )
            )
        }
    }

    private func executeToolCall(_ call: OpenAIModels.ToolCall) async -> String {
        do {
            let args: JSONValue? = call.function.arguments.isEmpty
                ? nil
                : try JSONCoding.decode(JSONValue.self, from: Data(call.function.arguments.utf8))
            let result = try await mcpService.callTool(name: call.function.name, arguments: args)
            return result.content.compactMap(\.text).joined(separator: "\n")
        } catch {
            return "Tool error: \(error.localizedDescription)"
        }
    }

    private func makeResponse(
        id: String,
        model: String,
        messages: [OpenAIModels.ChatMessage],
        text: String,
        promptTokens: Int,
        completionTokens: Int,
        finishReason: String
    ) -> OpenAIModels.ChatCompletionResponse {
        OpenAIModels.ChatCompletionResponse(
            id: id,
            created: Int64(Date().timeIntervalSince1970),
            model: model,
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text(text)),
                finishReason: finishReason
            )],
            usage: .init(
                promptTokens: promptTokens,
                completionTokens: completionTokens,
                totalTokens: promptTokens + completionTokens
            )
        )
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
