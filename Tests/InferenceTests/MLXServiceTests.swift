import Foundation
@testable import Inference
import LLMServerModels
import Testing

struct MLXServiceTests {
    @Test("completeChat converts tool invocation into OpenAI tool call response")
    func completeChatToolInvocation() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(
            response: .failure(ServiceToolInvocation(toolName: "lookup_weather", jsonArguments: #"{"city":"SF"}"#))
        )
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let response = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            tools: [.init(function: .init(name: "lookup_weather", parameters: .object([:])))]
        ))

        #expect(response.choices.first?.finishReason == "tool_calls")
        #expect(response.choices.first?.message.toolCalls?.first?.function.name == "lookup_weather")
    }

    @Test("streamChat converts streaming tool hints into chunk tool call")
    func streamChatToolInvocation() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(
            streamFactory: {
                AsyncThrowingStream { continuation in
                    continuation.yield(StreamingToolHint.encode("lookup_weather"))
                    continuation.yield(StreamingToolHint.encodeArgs(#"{"city":"SF"}"#))
                    continuation.finish(throwing: ServiceToolInvocation(
                        toolName: "lookup_weather",
                        jsonArguments: #"{"city":"SF"}"#
                    ))
                }
            }
        )
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            tools: [.init(function: .init(name: "lookup_weather", parameters: .object([:])))]
        ))

        var chunks: [OpenAIModels.ChatCompletionChunk] = []
        for try await chunk in stream {
            chunks.append(chunk)
        }

        let toolChunk = try #require(chunks.last)
        #expect(toolChunk.choices.first?.finishReason == "tool_calls")
        #expect(toolChunk.choices.first?.delta.toolCalls?.first?.function.name == "lookup_weather")
    }

    @Test("streamChat drains tool invocations through usage and emits tool_calls with cached tokens")
    func streamChatDrainsToolInvocationThroughUsage() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        final class CompletionFlag: @unchecked Sendable {
            var finished = false
        }
        let flag = CompletionFlag()
        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.toolInvocation(name: "lookup_weather", argsJSON: #"{"city":"SF"}"#))
                continuation.yield(.usage(promptTokens: 6000, completionTokens: 18, cachedTokens: 5940))
                flag.finished = true
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("weather in SF"))],
            tools: [.init(function: .init(name: "lookup_weather", parameters: .object([:])))]
        ))

        var chunks: [OpenAIModels.ChatCompletionChunk] = []
        for try await chunk in stream {
            chunks.append(chunk)
        }

        #expect(flag.finished, "streamChat must drain eventStream through usage instead of cancelling early")
        let finishReasons = chunks.compactMap { $0.choices.first?.finishReason }
        #expect(finishReasons == ["tool_calls"])
        let toolChunk = try #require(chunks.first { $0.choices.first?.finishReason == "tool_calls" })
        #expect(toolChunk.choices.first?.delta.toolCalls?.first?.function.name == "lookup_weather")
        #expect(toolChunk.usage?.promptTokens == 6000)
        #expect(toolChunk.usage?.promptTokensDetails?.cachedTokens == 5940)
    }

    @Test("streamChat assigns incrementing indices to parallel tool calls while completeChat omits index")
    func streamChatAssignsParallelToolCallIndices() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.toolInvocation(name: "observe_world", argsJSON: "{}"))
                continuation.yield(.toolInvocation(name: "inventory", argsJSON: "{}"))
                continuation.yield(.usage(promptTokens: 100, completionTokens: 12, cachedTokens: 0))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)
        let req = OpenAIModels.ChatCompletionRequest(
            model: "org/model",
            messages: [.init(role: "user", content: .text("check"))],
            tools: [
                .init(function: .init(name: "observe_world", parameters: .object([:]))),
                .init(function: .init(name: "inventory", parameters: .object([:])))
            ]
        )

        let stream = try await service.streamChat(request: req)
        var chunks: [OpenAIModels.ChatCompletionChunk] = []
        for try await chunk in stream {
            chunks.append(chunk)
        }
        let toolChunk = try #require(chunks.first { $0.choices.first?.finishReason == "tool_calls" })
        let streamedCalls = try #require(toolChunk.choices.first?.delta.toolCalls)
        #expect(streamedCalls.count == 2)
        #expect(streamedCalls[0].index == 0)
        #expect(streamedCalls[0].function.name == "observe_world")
        #expect(streamedCalls[1].index == 1)
        #expect(streamedCalls[1].function.name == "inventory")

        let response = try await service.completeChat(request: req)
        let completeCalls = try #require(response.choices.first?.message.toolCalls)
        #expect(completeCalls.count == 2)
        #expect(completeCalls[0].index == nil)
        #expect(completeCalls[1].index == nil)
    }

    @Test("completeChat converts multiple tool invocations into OpenAI tool call response")
    func completeChatMultipleToolInvocations() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.toolInvocation(name: "search", argsJSON: #"{"q":"swift"}"#))
                continuation.yield(.toolInvocation(name: "lookup_weather", argsJSON: #"{"city":"SF"}"#))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let response = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            tools: [
                .init(function: .init(name: "search", parameters: .object([:]))),
                .init(function: .init(name: "lookup_weather", parameters: .object([:])))
            ]
        ))

        let toolCalls = try #require(response.choices.first?.message.toolCalls)
        #expect(response.choices.first?.finishReason == "tool_calls")
        #expect(toolCalls.count == 2)
        #expect(toolCalls[0].function.name == "search")
        #expect(toolCalls[1].function.name == "lookup_weather")
    }

    @Test("streamNormalizedEvents emits multiple toolInvocation events for multiple tool calls")
    func streamNormalizedEventsEmitsMultipleToolInvocations() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.toolInvocation(name: "search", argsJSON: #"{"q":"swift"}"#))
                continuation.yield(.toolInvocation(name: "lookup_weather", argsJSON: #"{"city":"SF"}"#))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamNormalizedEvents(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        var events: [NormalizedStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }

        #expect(events.contains(.toolInvocation(name: "search", argsJSON: #"{"q":"swift"}"#)))
        #expect(events.contains(.toolInvocation(name: "lookup_weather", argsJSON: #"{"city":"SF"}"#)))
    }

    @Test("session id is propagated into runtime generation parameters")
    func sessionIdPropagation() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            sessionId: "bench-session"
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.sessionId == "bench-session")
    }

    @Test("sampling overrides are propagated into runtime generation parameters")
    func samplingOverridesPropagation() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            topP: 0.88,
            topK: 31,
            minP: 0.14
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.topPOverride == 0.88)
        #expect(generation?.topKOverride == 31)
        #expect(generation?.minPOverride == 0.14)
    }

    @Test("completeChat priority is propagated into runtime generation parameters")
    func completeChatPriorityPropagation() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ), priority: .high)

        let generation = await runtime.lastGeneration
        #expect(generation?.priority == .high)
    }

    @Test("streamChat priority is propagated into runtime generation parameters")
    func streamChatPriorityPropagation() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.streamChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ), priority: .low)

        let generation = await runtime.lastGeneration
        #expect(generation?.priority == .low)
    }

    @Test("streamNormalizedEvents priority is propagated into runtime generation parameters")
    func streamNormalizedEventsPriorityPropagation() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.streamNormalizedEvents(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ), priority: .high)

        let generation = await runtime.lastGeneration
        #expect(generation?.priority == .high)
    }

    @Test("completeChat disables thinking by default in runtime generation parameters")
    func completeChatDisablesThinkingByDefault() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.thinking == .disabled)
    }

    @Test("completeChat enables thinking when include_reasoning is true")
    func completeChatEnablesThinkingWhenRequested() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            includeReasoning: true
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.thinking == .enabled)
    }

    @Test("completeChat propagates thinking_budget into runtime generation parameters")
    func completeChatPropagatesThinkingBudget() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            thinkingBudget: 96
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.thinkingBudgetTokens == 96)
    }

    @Test("completeChat propagates reasoning_effort into runtime generation parameters")
    func completeChatPropagatesReasoningEffort() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            reasoningEffort: "low"
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.reasoningEffort == "low")
    }

    @Test("draftStrategy is propagated from request when draft_strategy=mtp")
    func draftStrategyMTPPropagated() async throws {
        let root = try makeModelRoot(configJSON: #"{"model_type":"qwen3_5","mtp_num_hidden_layers":1}"#)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            draftStrategy: "mtp",
            blockSize: 6
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.draftStrategy == .mtp(blockSize: 6))
        #expect(generation?.draftModelPath != nil)
    }

    @Test("profile mtp uses speculativeBlockSize when request has no block_size")
    func profileMTPUsesSpeculativeBlockSize() async throws {
        let root = try makeModelRoot(configJSON: #"{"model_type":"qwen3_5","mtp_num_hidden_layers":1}"#)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(
            modelsDirectory: root,
            runtime: runtime,
            speculativeDecodingProfile: .mtp,
            speculativeBlockSize: 8
        )

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.draftStrategy == .mtp(blockSize: 8))
    }

    @Test("MLXService accepts maxConcurrentInferenceSlots parameter")
    func acceptsConcurrencyParameter() async {
        let service = MLXService(modelsDirectory: "/tmp", maxConcurrentInferenceSlots: 4)
        let pending = await service.pendingQueueDepth()
        let active = await service.activeSlotCount()
        #expect(pending == 0)
        #expect(active == 0)
    }

    @Test("queueDepth() returns runtime pending depth, not protocol default zero")
    func queueDepthDelegatesToRuntime() async {
        let runtime = StubRuntime(pendingDepth: 3)
        let service = MLXService(modelsDirectory: "/tmp", runtime: runtime)
        let depth = await service.queueDepth()
        #expect(depth == 3)
    }

    @Test("activeSlotCount() returns runtime active slots via protocol method")
    func activeSlotCountDelegatesToRuntime() async {
        let runtime = StubRuntime(activeSlots: 2)
        let service = MLXService(modelsDirectory: "/tmp", runtime: runtime)
        let count = await service.activeSlotCount()
        #expect(count == 2)
    }

    @Test("queueCapacity() returns runtime queue capacity")
    func queueCapacityDelegatesToRuntime() async {
        let runtime = StubRuntime(queueCapacity: 8)
        let service = MLXService(modelsDirectory: "/tmp", runtime: runtime)
        let capacity = await service.queueCapacity()
        #expect(capacity == 8)
    }

    @Test("slotCapacity() returns runtime slot capacity")
    func slotCapacityDelegatesToRuntime() async {
        let runtime = StubRuntime(slotCapacity: 4)
        let service = MLXService(modelsDirectory: "/tmp", runtime: runtime)
        let capacity = await service.slotCapacity()
        #expect(capacity == 4)
    }

    @Test("queueStatusSnapshot() returns runtime snapshot")
    func queueStatusSnapshotDelegatesToRuntime() async {
        let snapshot = QueueStatusSnapshot(queueDepth: 3, activeSlots: 2, queueCapacity: 8, slotCapacity: 4)
        let runtime = StubRuntime(queueStatusSnapshot: snapshot)
        let service = MLXService(modelsDirectory: "/tmp", runtime: runtime)
        let result = await service.queueStatusSnapshot()
        #expect(result == snapshot)
    }

    @Test("unloadCachedModels rejects when inference is active")
    func unloadCachedModelsRejectsWhenBusy() async {
        let snapshot = QueueStatusSnapshot(queueDepth: 0, activeSlots: 1, queueCapacity: 8, slotCapacity: 4)
        let runtime = StubRuntime(queueStatusSnapshot: snapshot)
        let service = MLXService(modelsDirectory: "/tmp", runtime: runtime)
        await #expect(throws: ModelUnloadError.inferenceBusy) {
            try await service.unloadCachedModels()
        }
    }

    @Test("unloadCachedModels rejects when queue has pending requests")
    func unloadCachedModelsRejectsWhenQueued() async {
        let snapshot = QueueStatusSnapshot(queueDepth: 2, activeSlots: 0, queueCapacity: 8, slotCapacity: 4)
        let runtime = StubRuntime(queueStatusSnapshot: snapshot)
        let service = MLXService(modelsDirectory: "/tmp", runtime: runtime)
        await #expect(throws: ModelUnloadError.inferenceBusy) {
            try await service.unloadCachedModels()
        }
    }

    @Test("unloadCachedModels delegates to runtime when idle")
    func unloadCachedModelsWhenIdle() async throws {
        let runtime = StubRuntime(unloadResult: ["org/model-a", "org/model-b"])
        let service = MLXService(modelsDirectory: "/tmp", runtime: runtime)
        let unloaded = try await service.unloadCachedModels()
        #expect(unloaded == ["org/model-a", "org/model-b"])
        #expect(await runtime.didUnload == true)
    }

    @Test("prefixCacheStats() returns runtime stats")
    func prefixCacheStatsDelegatesToRuntime() async {
        let runtime = StubRuntime(prefixCacheStats: PrefixCacheStats(hits: 3, misses: 5, warmups: 2, invalidations: 1))
        let service = MLXService(modelsDirectory: "/tmp", runtime: runtime)
        let stats = await service.prefixCacheStats()
        #expect(stats.hits == 3)
        #expect(stats.misses == 5)
        #expect(stats.warmups == 2)
        #expect(stats.invalidations == 1)
    }

    @Test("two concurrent streamChat requests both run simultaneously when slots > 1")
    func concurrentStreamChatWithSchedulerBackend() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let backend = BlockingBackend()
        let runtime = GenerationSessionManager(generationBackend: backend, maxConcurrentSlots: 2)
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let request = OpenAIModels.ChatCompletionRequest(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        )

        async let s1 = service.streamChat(request: request)
        async let s2 = service.streamChat(request: request)

        let id1 = await backend.waitForCall()
        let id2 = await backend.waitForCall()
        #expect(id1 != id2)

        await backend.releaseAll()

        _ = try await s1
        _ = try await s2
    }

    @Test("repetitionPenalty is propagated into runtime generation parameters")
    func repetitionPenaltyPropagation() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            repetitionPenalty: 1.3
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.repetitionPenalty == 1.3)
    }

    @Test("repetitionPenalty nil when absent from request")
    func repetitionPenaltyNilWhenAbsent() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.repetitionPenalty == nil)
    }

    @Test("presencePenalty and frequencyPenalty are propagated into runtime generation parameters")
    func penaltiesPropagation() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            presencePenalty: 0.6,
            frequencyPenalty: 0.4
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.presencePenalty == 0.6)
        #expect(generation?.frequencyPenalty == 0.4)
    }

    @Test("presencePenalty and frequencyPenalty nil when absent from request")
    func penaltiesNilWhenAbsent() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.presencePenalty == nil)
        #expect(generation?.frequencyPenalty == nil)
    }

    @Test("completeChat with default (non-concurrent) MLXService returns a response")
    func completeChatNonConcurrentRegression() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let response = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        #expect(response.choices.first?.message.role == "assistant")
    }

    @Test("completeChat throws unsupportedQuantization for 1-bit model")
    func completeChatRejectsUnsupportedQuantization() async throws {
        let root = try makeModelRoot(configJSON: #"{"quantization":{"bits":1}}"#)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        await #expect(throws: MLXServiceError.unsupportedQuantization(1)) {
            _ = try await service.completeChat(request: .init(
                model: "org/model",
                messages: [.init(role: "user", content: .text("hi"))]
            ))
        }
    }

    @Test("streamChat throws unsupportedQuantization for 1-bit model")
    func streamChatRejectsUnsupportedQuantization() async throws {
        let root = try makeModelRoot(configJSON: #"{"quantization":{"bits":1}}"#)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        await #expect(throws: MLXServiceError.unsupportedQuantization(1)) {
            _ = try await service.streamChat(request: .init(
                model: "org/model",
                messages: [.init(role: "user", content: .text("hi"))]
            ))
        }
    }

    @Test("completeChat validates quantization from JSON5 config")
    func completeChatRejectsUnsupportedQuantizationFromJSON5() async throws {
        let root = try makeModelRoot(configJSON: #"""
        {
            quantization: {
                bits: 1,
            },
        }
        """#)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        await #expect(throws: MLXServiceError.unsupportedQuantization(1)) {
            _ = try await service.completeChat(request: .init(
                model: "org/model",
                messages: [.init(role: "user", content: .text("hi"))]
            ))
        }
    }

    @Test("completeChat accepts supported 4-bit quantization")
    func completeChatAcceptsSupportedQuantization() async throws {
        let root = try makeModelRoot(configJSON: #"{"quantization":{"bits":4}}"#)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let response = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        #expect(response.choices.first?.message.role == "assistant")
    }

    @Test("streamNormalizedEvents emits content events for plain tokens")
    func streamNormalizedEventsEmitsContent() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("Hello"))
                continuation.yield(.tokens(" world"))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamNormalizedEvents(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        var events: [NormalizedStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }

        #expect(events.contains(.content("Hello")))
        #expect(events.contains(.content(" world")))
        #expect(events.contains(.finish(reason: "stop")))
    }

    @Test("streamNormalizedEvents emits reasoning events for reasoning tokens")
    func streamNormalizedEventsEmitsReasoning() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.reasoning("let me think"))
                continuation.yield(.tokens("answer"))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamNormalizedEvents(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        var events: [NormalizedStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }

        #expect(events.contains(.reasoning("let me think")))
        #expect(events.contains(.content("answer")))
    }

    @Test("streamNormalizedEvents emits toolInvocation for tool calls")
    func streamNormalizedEventsEmitsToolInvocation() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.toolInvocation(name: "get_weather", argsJSON: #"{"city":"SF"}"#))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamNormalizedEvents(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        var events: [NormalizedStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }

        #expect(events.contains(.toolInvocation(name: "get_weather", argsJSON: #"{"city":"SF"}"#)))
    }

    @Test("streamChat default path strips reasoning events and passes through content tokens")
    func streamChatDefaultPathStripsReasoning() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.reasoning("internal thought"))
                continuation.yield(.tokens("Hello"))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        var contentTokens: [String] = []
        var hasReasoningContent = false
        for try await chunk in stream {
            if let rc = chunk.choices.first?.delta.reasoningContent, !rc.isEmpty {
                hasReasoningContent = true
            }
            if let c = chunk.choices.first?.delta.content {
                contentTokens.append(c)
            }
        }

        #expect(!hasReasoningContent)
        #expect(contentTokens.contains("Hello"))
    }

    @Test("streamChat GLM-style: reasoning before content — content token is not dropped")
    func streamChatGLMStyleReasoningBeforeContentNotDropped() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.reasoning("thinking..."))
                continuation.yield(.tokens("The answer is 42."))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        var contentTokens: [String] = []
        for try await chunk in stream {
            if let c = chunk.choices.first?.delta.content {
                contentTokens.append(c)
            }
        }

        #expect(contentTokens.contains("The answer is 42."))
    }

    @Test("streamNormalizedEvents GLM-style: both reasoning and content events are present")
    func streamNormalizedEventsGLMStyleBothPresent() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.reasoning("thinking..."))
                continuation.yield(.tokens("The answer is 42."))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamNormalizedEvents(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        var events: [NormalizedStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }

        #expect(events.contains(.reasoning("thinking...")))
        #expect(events.contains(.content("The answer is 42.")))
        let reasoningIdx = try #require(events.firstIndex(of: .reasoning("thinking...")))
        let contentIdx = try #require(events.firstIndex(of: .content("The answer is 42.")))
        #expect(reasoningIdx < contentIdx)
    }

    @Test("completeChat returns non-zero usage when runtime emits usage event")
    func completeChatReturnsNonZeroUsage() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("hi"))
                continuation.yield(.usage(promptTokens: 12, completionTokens: 3))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let response = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hello"))]
        ))

        #expect(response.usage?.promptTokens == 12)
        #expect(response.usage?.completionTokens == 3)
    }

    @Test("streamChat emits a chunk with usage field when runtime emits usage event")
    func streamChatEmitsChunkWithUsage() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("hi"))
                continuation.yield(.usage(promptTokens: 8, completionTokens: 2))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hello"))]
        ))

        var usageChunk: OpenAIModels.ChatCompletionChunk?
        for try await chunk in stream where chunk.usage != nil {
            usageChunk = chunk
        }

        #expect(usageChunk?.usage?.promptTokens == 8)
        #expect(usageChunk?.usage?.completionTokens == 2)
    }

    @Test("completeChat sets xLoopDetected in usage when runtime signals loop")
    func completeChatSetsXLoopDetectedOnLoop() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("hi"))
                continuation.yield(.usage(promptTokens: 5, completionTokens: 64, loopDetected: true))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let response = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hello"))]
        ))

        #expect(response.usage?.xLoopDetected == true)
    }

    @Test("completeChat does not set xLoopDetected in usage for normal completion")
    func completeChatDoesNotSetXLoopDetectedOnNormalCompletion() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("hi"))
                continuation.yield(.usage(promptTokens: 5, completionTokens: 3))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let response = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hello"))]
        ))

        #expect(response.usage?.xLoopDetected == nil)
    }

    @Test("streamChat sets xLoopDetected in usage chunk when runtime signals loop")
    func streamChatSetsXLoopDetectedOnLoop() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("hi"))
                continuation.yield(.usage(promptTokens: 5, completionTokens: 64, loopDetected: true))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hello"))]
        ))

        var usageChunk: OpenAIModels.ChatCompletionChunk?
        for try await chunk in stream where chunk.usage != nil {
            usageChunk = chunk
        }

        #expect(usageChunk?.usage?.xLoopDetected == true)
    }

    @Test("streamChat does not set xLoopDetected in usage chunk for normal completion")
    func streamChatDoesNotSetXLoopDetectedOnNormalCompletion() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("hi"))
                continuation.yield(.usage(promptTokens: 5, completionTokens: 3))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hello"))]
        ))

        var usageChunk: OpenAIModels.ChatCompletionChunk?
        for try await chunk in stream where chunk.usage != nil {
            usageChunk = chunk
        }

        #expect(usageChunk?.usage?.xLoopDetected == nil)
    }

    @Test("streamNormalizedEvents propagates loopDetected in usage event")
    func streamNormalizedEventsPropagatesLoopDetected() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("looping"))
                continuation.yield(.usage(promptTokens: 4, completionTokens: 64, loopDetected: true))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamNormalizedEvents(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        var loopDetected = false
        for try await event in stream {
            if case let .usage(_, _, _, flag) = event {
                loopDetected = flag
            }
        }

        #expect(loopDetected)
    }

    @Test("xLoopDetected is omitted from JSON when nil")
    func xLoopDetectedOmittedFromJSONWhenNil() throws {
        let usage = OpenAIModels.Usage(promptTokens: 1, completionTokens: 2, totalTokens: 3)
        let data = try JSONCoding.encode(usage)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(!json.contains("x_loop_detected"))
    }

    @Test("xLoopDetected is present in JSON when true")
    func xLoopDetectedPresentInJSONWhenTrue() throws {
        let usage = OpenAIModels.Usage(promptTokens: 1, completionTokens: 2, totalTokens: 3, xLoopDetected: true)
        let data = try JSONCoding.encode(usage)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"x_loop_detected\":true"))
    }

    @Test("streamChat cancels inference slot when consumer abandons the output stream")
    func streamChatCancelsInferenceSlotOnAbandon() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let backend = SlowStreamingBackend()
        let runtime = GenerationSessionManager(generationBackend: backend, maxConcurrentSlots: 2)
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        do {
            let stream = try await service.streamChat(request: .init(
                model: "org/model",
                messages: [.init(role: "user", content: .text("hi"))]
            ))

            let consumeTask = Task {
                for try await chunk in stream where chunk.choices.first?.delta.content != nil {
                    return
                }
            }

            try await Task.sleep(for: .milliseconds(200))
            consumeTask.cancel()
            _ = await consumeTask.result
        }

        let slotReleased = try await withThrowingTaskGroup(of: Bool.self) { group in
            group.addTask {
                while await runtime.activeSlotCount() > 0 {
                    try await Task.sleep(for: .milliseconds(50))
                }
                return true
            }
            group.addTask {
                try await Task.sleep(for: .seconds(2))
                return false
            }
            let result = try await group.next() ?? false
            group.cancelAll()
            return result
        }

        #expect(slotReleased, "Inference slot must be released when consumer abandons streamChat output")
    }

    @Test("streamNormalizedEvents cancels inference slot when consumer abandons the output stream")
    func streamNormalizedEventsCancelsInferenceSlotOnAbandon() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let backend = SlowStreamingBackend()
        let runtime = GenerationSessionManager(generationBackend: backend, maxConcurrentSlots: 2)
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        do {
            let stream = try await service.streamNormalizedEvents(request: .init(
                model: "org/model",
                messages: [.init(role: "user", content: .text("hi"))]
            ))

            let consumeTask = Task {
                for try await event in stream {
                    if case .content = event {
                        return
                    }
                }
            }

            try await Task.sleep(for: .milliseconds(200))
            consumeTask.cancel()
            _ = await consumeTask.result
        }

        let slotReleased = try await withThrowingTaskGroup(of: Bool.self) { group in
            group.addTask {
                while await runtime.activeSlotCount() > 0 {
                    try await Task.sleep(for: .milliseconds(50))
                }
                return true
            }
            group.addTask {
                try await Task.sleep(for: .seconds(2))
                return false
            }
            let result = try await group.next() ?? false
            group.cancelAll()
            return result
        }

        #expect(slotReleased, "Inference slot must be released when consumer abandons streamNormalizedEvents output")
    }

    @Test("streamNormalizedEvents Qwen-style: content-only output has no reasoning events")
    func streamNormalizedEventsQwenStyleContentOnly() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("The answer is 42."))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamNormalizedEvents(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        var events: [NormalizedStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }

        #expect(!events.contains(where: {
            if case .reasoning = $0 {
                return true
            }
            return false
        }))
        #expect(events.contains(.content("The answer is 42.")))
    }

    @Test("completeChat reports cached_tokens in prompt_tokens_details")
    func completeChatReportsCachedTokens() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("result"))
                continuation.yield(.usage(promptTokens: 10, completionTokens: 3, cachedTokens: 7))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)
        let response = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hello"))]
        ))
        #expect(response.usage?.promptTokensDetails?.cachedTokens == 7)
    }

    @Test("streamChat reports cached_tokens in usage chunk")
    func streamChatReportsCachedTokens() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("result"))
                continuation.yield(.usage(promptTokens: 10, completionTokens: 3, cachedTokens: 7))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hello"))]
        ))
        var usageChunk: OpenAIModels.ChatCompletionChunk?
        for try await chunk in stream where chunk.usage != nil {
            usageChunk = chunk
        }
        #expect(usageChunk?.usage?.promptTokensDetails?.cachedTokens == 7)
    }

    @Test("draftModelId is propagated from request into runtime generation parameters")
    func draftModelIdPropagatedFromRequest() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            draftModel: "org/draft"
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.draftModelId == "org/draft")
    }

    @Test("draftModelPath is nil when draft model does not exist on disk")
    func draftModelPathNilWhenDraftModelNotOnDisk() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            draftModel: "org/nonexistent-draft"
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.draftModelPath == nil)
    }

    @Test("draftModelPath is resolved when draft model exists on disk")
    func draftModelPathResolvedWhenDraftModelExistsOnDisk() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let draftDir = URL(fileURLWithPath: root).appendingPathComponent("org/draft", isDirectory: true)
        try FileManager.default.createDirectory(at: draftDir, withIntermediateDirectories: true)
        try "{}".write(to: draftDir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try Data().write(to: draftDir.appendingPathComponent("tokenizer.json"))
        try Data().write(to: draftDir.appendingPathComponent("model.safetensors"))

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            draftModel: "org/draft"
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.draftModelPath != nil)
    }

    @Test("numDraftTokens is propagated from request into runtime generation parameters")
    func numDraftTokensPropagatedFromRequest() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            numDraftTokens: 4
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.numDraftTokens == 4)
    }

    @Test("numDraftTokens defaults to 2 when absent from request")
    func numDraftTokensDefaultsTo2WhenAbsent() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.numDraftTokens == 2)
    }

    @Test("topLogprobs is propagated into runtime generation parameters")
    func topLogprobsPropagation() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            topLogprobs: 5
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.topLogprobs == 5)
    }

    @Test("topLogprobs is nil when absent from request")
    func topLogprobsNilWhenAbsent() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.topLogprobs == nil)
    }

    @Test("draftStrategy is propagated from request when draft_strategy=dflash")
    func draftStrategyDFlashPropagated() async throws {
        let root = try makeModelRoot(configJSON: #"{"model_type":"qwen3"}"#)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }
        let drafterPath = try makeDraftModel(root: root, id: "org/drafter")

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            draftStrategy: "dflash",
            drafterPath: drafterPath,
            blockSize: 16
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.draftStrategy == .dflash(blockSize: 16))
    }

    @Test("draftStrategy is propagated from request when draft_strategy=ddtree")
    func draftStrategyDDTreePropagated() async throws {
        let root = try makeModelRoot(configJSON: #"{"model_type":"qwen3"}"#)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }
        let drafterPath = try makeDraftModel(root: root, id: "org/drafter")

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            draftStrategy: "ddtree",
            drafterPath: drafterPath,
            blockSize: 4,
            branchingBudget: 32
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.draftStrategy == .ddtree(branchingBudget: 32, blockSize: 4))
    }

    @Test("draftStrategyDefaults to nil when absent from request")
    func draftStrategyNilWhenAbsent() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.draftStrategy == nil)
    }

    @Test("streamNormalizedEvents propagates draftStrategy from request")
    func streamNormalizedEventsDraftStrategyPropagated() async throws {
        let root = try makeModelRoot(configJSON: #"{"model_type":"qwen3"}"#)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }
        let drafterPath = try makeDraftModel(root: root, id: "org/drafter")

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamNormalizedEvents(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            draftStrategy: "dflash",
            drafterPath: drafterPath,
            blockSize: 8
        ))

        for try await _ in stream {}

        let generation = await runtime.lastGeneration
        #expect(generation?.draftStrategy == .dflash(blockSize: 8))
        #expect(generation?.draftModelPath == drafterPath)
    }

    @Test("dflash ignores a drafter path outside the models directory")
    func dflashRejectsUnsafeDrafterPath() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            draftStrategy: "dflash",
            drafterPath: "/custom/drafter",
            blockSize: 8
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.draftStrategy == nil)
        #expect(generation?.draftModelPath == nil)
        let diagnostics = await service.localRuntimeDiagnostics()
        #expect(diagnostics.speculativeFallbackReason == "drafter path is outside the models directory")
    }

    @Test("request-level draft settings override persisted speculative defaults and update diagnostics")
    func requestDraftSettingsOverridePersistedDefaults() async throws {
        let root = try makeModelRoot(configJSON: #"{"model_type":"qwen3"}"#)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }
        let configuredPath = try makeDraftModel(root: root, id: "org/configured")
        let requestedPath = try makeDraftModel(root: root, id: "org/requested")
        let runtime = StubRuntime()
        let service = MLXService(
            modelsDirectory: root,
            runtime: runtime,
            speculativeDecodingProfile: .ddtree,
            draftModelPaths: ["org/model": configuredPath]
        )

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            draftModel: "org/requested",
            draftStrategy: "dflash",
            blockSize: 8
        ))

        let generation = await runtime.lastGeneration
        let diagnostics = await service.localRuntimeDiagnostics()
        #expect(generation?.draftStrategy == .dflash(blockSize: 8))
        #expect(generation?.draftModelPath == requestedPath)
        #expect(diagnostics.speculativeProfile == .ddtree)
        #expect(diagnostics.speculativeActive)
        #expect(diagnostics.activeDraftStrategy == "dflash")
        #expect(diagnostics.activeDrafterPath == requestedPath)
    }

    @Test("completeChat populates Choice.logprobs from tokenLogprobs events")
    func completeChatPopulatesChoiceLogprobs() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokenLogprobs(TokenLogprobData(
                    token: "Hello",
                    logprob: -0.5,
                    topLogprobs: [
                        LogprobEntry(token: "Hello", logprob: -0.5),
                        LogprobEntry(token: "Hi", logprob: -1.2)
                    ]
                )))
                continuation.yield(.tokens("Hello"))
                continuation.yield(.usage(promptTokens: 5, completionTokens: 1))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let response = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            logprobs: true,
            topLogprobs: 2
        ))

        #expect(response.choices.first?.logprobs?.content?.count == 1)
        #expect(response.choices.first?.logprobs?.content?.first?.token == "Hello")
        #expect(response.choices.first?.logprobs?.content?.first?.topLogprobs.count == 2)
    }

    @Test("completeChat records last generation stats on runtime diagnostics")
    func completeChatRecordsLastGenerationStats() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }
        let stats = GenerationRuntimeStats(
            decodeTokensPerSecond: 41.5,
            promptTokensPerSecond: 800,
            generateTimeSeconds: 1.2,
            promptTimeSeconds: 0.1,
            proposedDraftTokens: 16,
            acceptedDraftTokens: 12,
            acceptanceRate: 0.75,
            meanAcceptedPerRound: 3,
            roundCount: 4,
            blockSize: 4
        )
        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("ok"))
                continuation.yield(.generationStats(stats))
                continuation.yield(.usage(promptTokens: 8, completionTokens: 2))
                continuation.finish()
            }
        })
        let service = MLXService(
            modelsDirectory: root,
            runtime: runtime,
            speculativeBlockSize: 8
        )

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        let diagnostics = await service.localRuntimeDiagnostics()
        #expect(diagnostics.speculativeBlockSize == 8)
        let recorded = try #require(diagnostics.lastGenerationStats)
        #expect(recorded.decodeTokensPerSecond == 41.5)
        #expect(recorded.acceptedDraftTokens == 12)
        #expect(recorded.acceptanceRate == 0.75)
        #expect(recorded.blockSize == 4)
    }

    @Test("streamChat populates ChunkChoice.logprobs from tokenLogprobs events")
    func streamChatPopulatesChunkChoiceLogprobs() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokenLogprobs(TokenLogprobData(
                    token: "Hello",
                    logprob: -0.5,
                    topLogprobs: [LogprobEntry(token: "Hello", logprob: -0.5)]
                )))
                continuation.yield(.tokens("Hello"))
                continuation.yield(.usage(promptTokens: 5, completionTokens: 1))
                continuation.finish()
            }
        })
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            logprobs: true,
            topLogprobs: 1
        ))

        var chunks: [OpenAIModels.ChatCompletionChunk] = []
        for try await chunk in stream {
            chunks.append(chunk)
        }

        let logprobChunk = chunks.first(where: { $0.choices.first?.logprobs != nil })
        #expect(logprobChunk != nil)
        #expect(logprobChunk?.choices.first?.logprobs?.content?.first?.token == "Hello")
    }

    private func makeModelRoot(configJSON: String = "{}") throws -> String {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let modelDir = root.appendingPathComponent("org/model", isDirectory: true)
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
        try configJSON.write(to: modelDir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try Data().write(to: modelDir.appendingPathComponent("tokenizer.json"))
        try Data().write(to: modelDir.appendingPathComponent("model.safetensors"))
        return root.path
    }

    private func makeDraftModel(root: String, id: String) throws -> String {
        let path = URL(fileURLWithPath: root).appendingPathComponent(id).path
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try #"{"model_type":"qwen3"}"#.write(
            toFile: "\(path)/config.json",
            atomically: true,
            encoding: .utf8
        )
        try "{}".write(toFile: "\(path)/tokenizer.json", atomically: true, encoding: .utf8)
        try Data([1]).write(to: URL(fileURLWithPath: "\(path)/model.safetensors"))
        return path
    }
}

private actor StubRuntime: GenerationSessionManaging {
    enum Response {
        case success(String)
        case failure(ServiceToolInvocation)
    }

    private let response: Response
    private let streamFactory: () -> AsyncThrowingStream<String, Error>
    private let eventStreamFactory: (() -> AsyncThrowingStream<ModelRuntimeEvent, Error>)?
    private let pendingDepthValue: Int
    private let activeSlotsValue: Int
    private let queueStatusSnapshotValue: QueueStatusSnapshot
    private let prefixCacheStatsValue: PrefixCacheStats
    private let unloadResult: [String]
    private(set) var didUnload = false
    private(set) var lastGeneration: GenerationParameters?

    init(
        response: Response = .success("ok"),
        streamFactory: @escaping () -> AsyncThrowingStream<String, Error> = {
            AsyncThrowingStream { continuation in
                continuation.yield("ok")
                continuation.finish()
            }
        },
        eventStreamFactory: (() -> AsyncThrowingStream<ModelRuntimeEvent, Error>)? = nil,
        pendingDepth: Int = 0,
        activeSlots: Int = 0,
        queueCapacity: Int = 0,
        slotCapacity: Int = 0,
        queueStatusSnapshot: QueueStatusSnapshot? = nil,
        prefixCacheStats: PrefixCacheStats = PrefixCacheStats(),
        unloadResult: [String] = []
    ) {
        self.response = response
        self.streamFactory = streamFactory
        self.eventStreamFactory = eventStreamFactory
        pendingDepthValue = pendingDepth
        activeSlotsValue = activeSlots
        queueStatusSnapshotValue = queueStatusSnapshot
            ?? QueueStatusSnapshot(
                queueDepth: pendingDepth,
                activeSlots: activeSlots,
                queueCapacity: queueCapacity,
                slotCapacity: slotCapacity
            )
        prefixCacheStatsValue = prefixCacheStats
        self.unloadResult = unloadResult
    }

    func pendingQueueDepth() async -> Int {
        pendingDepthValue
    }

    func activeSlotCount() async -> Int {
        activeSlotsValue
    }

    func queueStatusSnapshot() async -> QueueStatusSnapshot {
        queueStatusSnapshotValue
    }

    func prefixCacheStats() async -> PrefixCacheStats {
        prefixCacheStatsValue
    }

    func unloadAllCachedModels() async -> [String] {
        didUnload = true
        return unloadResult
    }

    func respondWithToolsAndUsage(_ request: GenerationRequest) async throws -> UsageResult {
        lastGeneration = request.generation
        if let factory = eventStreamFactory {
            var text = ""
            var promptTokens = 0
            var completionTokens = 0
            var cachedTokens = 0
            var loopDetected = false
            var logprobs: [TokenLogprobData] = []
            var toolInvocations: [ServiceToolInvocation] = []
            var generationStats: GenerationRuntimeStats?
            var finishReason = "stop"
            for try await event in factory() {
                if case let .finish(reason) = event {
                    finishReason = reason
                    continue
                }
                applyStubRuntimeEvent(
                    event,
                    text: &text,
                    promptTokens: &promptTokens,
                    completionTokens: &completionTokens,
                    cachedTokens: &cachedTokens,
                    loopDetected: &loopDetected,
                    logprobs: &logprobs,
                    toolInvocations: &toolInvocations,
                    generationStats: &generationStats
                )
            }
            if let firstInvocation = toolInvocations.first {
                throw ServiceToolInvocation(
                    toolName: firstInvocation.toolName,
                    jsonArguments: firstInvocation.jsonArguments,
                    toolCallId: firstInvocation.toolCallId,
                    toolInvocations: toolInvocations
                )
            }
            return UsageResult(
                text: text,
                promptTokens: promptTokens,
                completionTokens: completionTokens,
                cachedTokens: cachedTokens,
                loopDetected: loopDetected,
                logprobs: logprobs,
                generationStats: generationStats,
                finishReason: finishReason
            )
        }
        switch response {
        case let .success(text):
            return UsageResult(text: text, promptTokens: 0, completionTokens: 0)
        case let .failure(invocation):
            throw invocation
        }
    }

    func respondWithTools(_ request: GenerationRequest) async throws -> String {
        lastGeneration = request.generation
        switch response {
        case let .success(text):
            return text
        case let .failure(invocation):
            throw invocation
        }
    }

    func streamEventsWithTools(_ request: GenerationRequest) async throws
        -> AsyncThrowingStream<ModelRuntimeEvent, Error>
    {
        lastGeneration = request.generation
        if let factory = eventStreamFactory {
            return factory()
        }
        let flat = streamFactory()
        return AsyncThrowingStream { continuation in
            Task {
                do {
                    for try await chunk in flat {
                        continuation.yield(.tokens(chunk))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    func streamWithTools(_ request: GenerationRequest) async throws -> AsyncThrowingStream<String, Error> {
        lastGeneration = request.generation
        return streamFactory()
    }
}

private func applyStubRuntimeEvent(
    _ event: ModelRuntimeEvent,
    text: inout String,
    promptTokens: inout Int,
    completionTokens: inout Int,
    cachedTokens: inout Int,
    loopDetected: inout Bool,
    logprobs: inout [TokenLogprobData],
    toolInvocations: inout [ServiceToolInvocation],
    generationStats: inout GenerationRuntimeStats?
) {
    switch event {
    case .scheduling, .reasoning, .finish:
        break
    case .rejectedToolCall:
        break
    case let .tokens(t):
        text += t
    case let .usage(p, c, cached, loop):
        promptTokens = p
        completionTokens = c
        cachedTokens = cached
        loopDetected = loop
    case let .toolInvocation(name, argsJSON):
        toolInvocations.append(ServiceToolInvocation(toolName: name, jsonArguments: argsJSON))
    case let .tokenLogprobs(data):
        logprobs.append(data)
    case let .generationStats(stats):
        generationStats = stats
    }
}

private actor BlockingBackend: GenerationBackend {
    private(set) var activeCalls: [String: CheckedContinuation<Void, Never>] = [:]
    private var arrivals: [String] = []
    private var waiters: [CheckedContinuation<String, Never>] = []

    func waitForCall() async -> String {
        if !arrivals.isEmpty {
            return arrivals.removeFirst()
        }
        return await withCheckedContinuation { c in
            waiters.append(c)
        }
    }

    func releaseAll() {
        for continuation in activeCalls.values {
            continuation.resume()
        }
        activeCalls.removeAll()
    }

    private func registerAndBlock(id: String) async {
        await withCheckedContinuation { (blocker: CheckedContinuation<Void, Never>) in
            activeCalls[id] = blocker
            if let waiter = waiters.first {
                waiters.removeFirst()
                waiter.resume(returning: id)
            } else {
                arrivals.append(id)
            }
        }
    }

    nonisolated func generate(
        requestId: String,
        request _: GenerationRequest
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        Task {
            await registerAndBlock(id: requestId)
            continuation.yield(.tokens("ok"))
            continuation.finish()
        }
        return stream
    }
}

private final class SlowStreamingBackend: GenerationBackend, @unchecked Sendable {
    nonisolated func generate(
        requestId _: String,
        request _: GenerationRequest
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        let task = Task {
            for i in 1 ... 50 {
                guard !Task.isCancelled else { break }
                continuation.yield(.tokens("tok\(i)"))
                try? await Task.sleep(for: .milliseconds(40))
            }
            continuation.finish()
        }
        continuation.onTermination = { @Sendable _ in task.cancel() }
        return stream
    }
}

extension MLXServiceTests {
    @Test("listModels hides drafter sidecars from clients but keeps chat models")
    func listModelsHidesDrafterSidecars() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true).path
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }

        func makeModel(_ rel: String, config: String) throws {
            let dir = URL(fileURLWithPath: root).appendingPathComponent(rel, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try config.write(to: dir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
            try Data().write(to: dir.appendingPathComponent("tokenizer.json"))
            try Data([1]).write(to: dir.appendingPathComponent("model.safetensors"))
        }
        try makeModel("org/test-4bit", config: #"{"model_type": "qwen3_5"}"#)
        try makeModel("org/test-4bit-MTP-4bit", config: #"{"model_type": "qwen3_5_mtp"}"#)
        try makeModel(
            "org/test-4bit-dflash",
            config: #"{"model_type": "qwen3", "architectures": ["DFlash2DraftModel"], "dflash_config": {}}"#
        )

        let service = MLXService(modelsDirectory: root, runtime: StubRuntime())
        let listed = await service.listModels().map(\.id)
        #expect(listed.contains("org/test-4bit"), "the chat model stays listed")
        #expect(!listed.contains("org/test-4bit-MTP-4bit"), "MTP sidecars must not be listed to clients")
        #expect(
            !listed.contains("org/test-4bit-dflash"),
            "DFlash drafters must not be listed to clients"
        )

        // The resolver's own discovery path still sees the sidecars.
        let candidates = ModelDiscovery(fileManager: .default).draftModelCandidates(
            for: "org/test-4bit",
            at: root
        )
        #expect(!candidates.isEmpty, "drafter discovery is unaffected by the client-facing filter")
    }

    @Test("completeChat propagates finishReason length and defaults to stop")
    func completeChatPropagatesFinishReason() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let lengthRuntime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("cut"))
                continuation.yield(.finish(reason: "length"))
                continuation.yield(.usage(promptTokens: 5, completionTokens: 4))
                continuation.finish()
            }
        })
        let lengthService = MLXService(modelsDirectory: root, runtime: lengthRuntime)
        let lengthResp = try await lengthService.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            maxTokens: 4
        ))
        #expect(lengthResp.choices.first?.finishReason == "length")

        let defaultRuntime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("done"))
                continuation.yield(.usage(promptTokens: 5, completionTokens: 1))
                continuation.finish()
            }
        })
        let defaultService = MLXService(modelsDirectory: root, runtime: defaultRuntime)
        let defaultResp = try await defaultService.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))
        #expect(defaultResp.choices.first?.finishReason == "stop")
    }

    @Test("streamChat propagates finishReason length and preserves tool_calls")
    func streamChatPropagatesFinishReason() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let lengthRuntime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("cut"))
                continuation.yield(.finish(reason: "length"))
                continuation.yield(.usage(promptTokens: 5, completionTokens: 4))
                continuation.finish()
            }
        })
        let lengthService = MLXService(modelsDirectory: root, runtime: lengthRuntime)
        let lengthStream = try await lengthService.streamChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            maxTokens: 4
        ))
        var lengthChunks: [OpenAIModels.ChatCompletionChunk] = []
        for try await chunk in lengthStream {
            lengthChunks.append(chunk)
        }
        #expect(lengthChunks.last?.choices.first?.finishReason == "length")

        let toolRuntime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.toolInvocation(name: "ping", argsJSON: "{}"))
                continuation.yield(.finish(reason: "length"))
                continuation.yield(.usage(promptTokens: 5, completionTokens: 4))
                continuation.finish()
            }
        })
        let toolService = MLXService(modelsDirectory: root, runtime: toolRuntime)
        let toolStream = try await toolService.streamChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            maxTokens: 4
        ))
        var toolChunks: [OpenAIModels.ChatCompletionChunk] = []
        for try await chunk in toolStream {
            toolChunks.append(chunk)
        }
        #expect(toolChunks.last?.choices.first?.finishReason == "tool_calls")
    }

    @Test("streamNormalizedEvents emits single finish event with propagated reason at end")
    func streamNormalizedEventsPropagatesFinishReason() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let lengthRuntime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("cut"))
                continuation.yield(.finish(reason: "length"))
                continuation.yield(.usage(promptTokens: 5, completionTokens: 4))
                continuation.finish()
            }
        })
        let lengthService = MLXService(modelsDirectory: root, runtime: lengthRuntime)
        var lengthEvents: [NormalizedStreamEvent] = []
        for try await event in try await lengthService.streamNormalizedEvents(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            maxTokens: 4
        )) {
            lengthEvents.append(event)
        }
        let lengthFinishes = lengthEvents.compactMap { event -> String?? in
            if case let .finish(reason) = event { return .some(reason) }
            return nil
        }
        #expect(lengthFinishes.count == 1)
        #expect(lengthFinishes.first == .some("length"))
        #expect(lengthEvents.last == .finish(reason: "length"))

        let defaultRuntime = StubRuntime(eventStreamFactory: {
            AsyncThrowingStream { continuation in
                continuation.yield(.tokens("ok"))
                continuation.yield(.usage(promptTokens: 5, completionTokens: 1))
                continuation.finish()
            }
        })
        let defaultService = MLXService(modelsDirectory: root, runtime: defaultRuntime)
        var defaultEvents: [NormalizedStreamEvent] = []
        for try await event in try await defaultService.streamNormalizedEvents(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        )) {
            defaultEvents.append(event)
        }
        #expect(defaultEvents.last == .finish(reason: "stop"))
    }

    @Test("validateModelConfig caches valid and invalid results per path until unloadCachedModels")
    func validateModelConfigCachesUntilUnload() async throws {
        let root = try makeModelRoot(configJSON: #"{"quantization":{"bits":4}}"#)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let configURL = URL(fileURLWithPath: root).appendingPathComponent("org/model/config.json")
        let service = MLXService(modelsDirectory: root, runtime: StubRuntime())
        let req = OpenAIModels.ChatCompletionRequest(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        )

        _ = try await service.completeChat(request: req)
        try #"{"quantization":{"bits":1}}"#.write(to: configURL, atomically: true, encoding: .utf8)
        _ = try await service.completeChat(request: req)

        _ = try await service.unloadCachedModels()
        await #expect(throws: MLXServiceError.unsupportedQuantization(1)) {
            _ = try await service.completeChat(request: req)
        }

        try #"{"quantization":{"bits":4}}"#.write(to: configURL, atomically: true, encoding: .utf8)
        await #expect(throws: MLXServiceError.unsupportedQuantization(1)) {
            _ = try await service.completeChat(request: req)
        }

        _ = try await service.unloadCachedModels()
        let response = try await service.completeChat(request: req)
        #expect(response.choices.first?.message.role == "assistant")
    }

    @Test("prepareGenerationRequest skips cachedModelsListing when speculative profile is off without overrides")
    func skipsCachedModelsListingWhenSpeculativeOff() async throws {
        let root = try makeModelRoot(configJSON: #"{"model_type":"qwen3_5"}"#)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let offService = MLXService(modelsDirectory: root, runtime: StubRuntime(), speculativeDecodingProfile: .off)
        _ = try await offService.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))
        #expect(offService._testHasListingCache() == false)

        let mtpService = MLXService(modelsDirectory: root, runtime: StubRuntime(), speculativeDecodingProfile: .mtp)
        _ = try await mtpService.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))
        #expect(mtpService._testHasListingCache() == true)

        let strategyOverride = MLXService(
            modelsDirectory: root,
            runtime: StubRuntime(),
            speculativeDecodingProfile: .off
        )
        _ = try await strategyOverride.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            draftStrategy: "mtp"
        ))
        #expect(strategyOverride._testHasListingCache() == true)

        let modelOverride = MLXService(
            modelsDirectory: root,
            runtime: StubRuntime(),
            speculativeDecodingProfile: .off
        )
        _ = try await modelOverride.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            draftModel: "org/draft"
        ))
        #expect(modelOverride._testHasListingCache() == true)

        let pathOverride = MLXService(
            modelsDirectory: root,
            runtime: StubRuntime(),
            speculativeDecodingProfile: .off
        )
        _ = try await pathOverride.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            drafterPath: "org/draft"
        ))
        #expect(pathOverride._testHasListingCache() == true)
    }
}
