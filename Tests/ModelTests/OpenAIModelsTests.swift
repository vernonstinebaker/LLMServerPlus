import Foundation
import LLMServerModels
import Testing

struct OpenAIModelsTests {
    @Test("ChatCompletionRequest decode")
    func decodeRequest() throws {
        let json = Data("""
        {
            "model": "gpt-4",
            "messages": [{"role": "user", "content": "Hello"}],
            "session_id": "bench-session",
            "max_tokens": 100,
            "stream": true,
            "top_k": 24,
            "min_p": 0.15
        }
        """.utf8)
        let req = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: json)
        #expect(req.model == "gpt-4")
        #expect(req.messages.count == 1)
        #expect(req.messages[0].role == "user")
        #expect(req.sessionId == "bench-session")
        #expect(req.maxTokens == 100)
        #expect(req.stream == true)
        #expect(req.topK == 24)
        #expect(req.minP == 0.15)
        #expect(req.user == nil)
    }

    @Test("ChatCompletionRequest decodes max_completion_tokens as fallback for max_tokens")
    func decodeMaxCompletionTokens() throws {
        let fallbackJSON = Data("""
        {
            "model": "gpt-4",
            "messages": [{"role": "user", "content": "Hello"}],
            "max_completion_tokens": 1024
        }
        """.utf8)
        let fallbackReq = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: fallbackJSON)
        #expect(fallbackReq.maxTokens == 1024)

        let precedenceJSON = Data("""
        {
            "model": "gpt-4",
            "messages": [{"role": "user", "content": "Hello"}],
            "max_tokens": 512,
            "max_completion_tokens": 1024
        }
        """.utf8)
        let precedenceReq = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: precedenceJSON)
        #expect(precedenceReq.maxTokens == 512)
    }

    @Test("ChatCompletionRequest decodes and round-trips user and session_id")
    func decodeRequestUserField() throws {
        let json = Data("""
        {
            "model": "gpt-4",
            "messages": [{"role": "user", "content": "Hello"}],
            "session_id": "bench-session",
            "user": "bench-user"
        }
        """.utf8)
        let req = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: json)
        #expect(req.sessionId == "bench-session")
        #expect(req.user == "bench-user")

        let encoded = try JSONCoding.encode(req)
        let decoded = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: encoded)
        #expect(decoded.user == "bench-user")
        #expect(decoded.sessionId == "bench-session")
        let body = try #require(String(data: encoded, encoding: .utf8))
        #expect(body.contains(#""user":"bench-user""#) || body.contains(#""user" : "bench-user""#))

        let copied = req.with(model: "other-model")
        #expect(copied.user == "bench-user", "with(model:) forwards user")
        #expect(copied.sessionId == "bench-session")
        let streamCopied = req.with(stream: true)
        #expect(streamCopied.user == "bench-user", "with(stream:) forwards user")
    }

    @Test("ChatCompletionRequest decodes thinking_budget")
    func decodeThinkingBudget() throws {
        let json = Data("""
        {
            "model": "gpt-4",
            "messages": [{"role": "user", "content": "Hello"}],
            "thinking_budget": 128
        }
        """.utf8)
        let req = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: json)
        #expect(req.thinkingBudget == 128)
    }

    @Test("ChatCompletionRequest thinking_budget round-trips")
    func thinkingBudgetRoundTrip() throws {
        let request = OpenAIModels.ChatCompletionRequest(
            model: "local",
            messages: [.init(role: "user", content: .text("hi"))],
            thinkingBudget: 64
        )
        let data = try JSONCoding.encode(request)
        let decoded = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: data)
        #expect(decoded.thinkingBudget == 64)
    }

    @Test(
        "ChatCompletionRequest decodes reasoning_effort values",
        arguments: ["low", "medium", "high", "none"]
    )
    func decodeReasoningEffort(effort: String) throws {
        let json = Data("""
        {
            "model": "mlx-community/Qwen4-35B-A3B-4bit",
            "messages": [{"role": "user", "content": "Hello"}],
            "reasoning_effort": "\(effort)"
        }
        """.utf8)
        let req = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: json)
        #expect(req.reasoningEffort == effort)
    }

    @Test("ChatCompletionRequest reasoning_effort is nil when omitted and round-trips when set")
    func reasoningEffortOmittedAndRoundTrip() throws {
        let omittedJSON = Data("""
        {
            "model": "mlx-community/Qwen4-35B-A3B-4bit",
            "messages": [{"role": "user", "content": "Hello"}]
        }
        """.utf8)
        let omitted = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: omittedJSON)
        #expect(omitted.reasoningEffort == nil)
        let encodedOmitted = try #require(String(data: JSONCoding.encode(omitted), encoding: .utf8))
        #expect(!encodedOmitted.contains("reasoning_effort"))

        let request = OpenAIModels.ChatCompletionRequest(
            model: "mlx-community/Qwen4-35B-A3B-4bit",
            messages: [.init(role: "user", content: .text("hi"))],
            reasoningEffort: "low"
        )
        let encoded = try JSONCoding.encode(request)
        let decoded = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: encoded)
        #expect(decoded.reasoningEffort == "low")
        #expect(request.with(model: "other").reasoningEffort == "low")
        #expect(request.with(stream: true).reasoningEffort == "low")
    }

    @Test("ContentPart decodes video_url")
    func decodeVideoURLPart() throws {
        let json = Data("""
        {
            "model": "gpt-4",
            "messages": [{
                "role": "user",
                "content": [
                    {"type": "text", "text": "describe this"},
                    {"type": "video_url", "video_url": {"url": "https://example.com/clip.mp4"}}
                ]
            }]
        }
        """.utf8)
        let req = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: json)
        guard case let .parts(parts)? = req.messages[0].content else {
            Issue.record("Expected multipart content")
            return
        }
        #expect(parts.count == 2)
        #expect(parts[1].type == "video_url")
        #expect(parts[1].videoUrl?.url == "https://example.com/clip.mp4")
    }

    @Test("ChatCompletionRequest decodes string stop and JSON schema parameters")
    func decodeRequestWithStringStopAndToolSchema() throws {
        let json = Data("""
        {
            "model": "gpt-4",
            "messages": [{"role": "user", "content": "Hello"}],
            "stop": "DONE",
            "tools": [{
                "type": "function",
                "function": {
                    "name": "lookup",
                    "parameters": {
                        "type": "object",
                        "properties": {
                            "city": {"type": "string"}
                        }
                    }
                }
            }]
        }
        """.utf8)

        let req = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: json)
        #expect(req.stop == ["DONE"])
        if case let .object(schema)? = req.tools?.first?.function.parameters {
            #expect(schema["type"] == .string("object"))
        } else {
            Issue.record("Expected tool schema object")
        }
    }

    @Test("ChatCompletionResponse encode/decode round-trip")
    func roundTripResponse() throws {
        let response = OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-123",
            object: "chat.completion",
            created: 1_700_000_000,
            model: "gpt-4",
            choices: [OpenAIModels.Choice(
                index: 0,
                message: OpenAIModels.ChatMessage(role: "assistant", content: .text("Hi!")),
                finishReason: "stop"
            )],
            usage: OpenAIModels.Usage(promptTokens: 10, completionTokens: 5, totalTokens: 15)
        )
        let data = try JSONCoding.encode(response)
        let decoded = try JSONCoding.decode(OpenAIModels.ChatCompletionResponse.self, from: data)
        #expect(decoded.id == response.id)
        #expect(decoded.choices.count == 1)
        #expect(decoded.usage?.totalTokens == 15)
    }

    @Test("ChatCompletionChunk decode")
    func decodeChunk() throws {
        let json = Data("""
        {
            "id": "chatcmpl-456",
            "object": "chat.completion.chunk",
            "created": 1700000000,
            "model": "gpt-4",
            "choices": [{
                "index": 0,
                "delta": {"content": "Hello"},
                "finish_reason": null
            }]
        }
        """.utf8)
        let chunk = try JSONCoding.decode(OpenAIModels.ChatCompletionChunk.self, from: json)
        #expect(chunk.id == "chatcmpl-456")
        #expect(chunk.choices[0].delta.content == "Hello")
        #expect(chunk.choices[0].finishReason == nil)
    }

    @Test("ModelsResponse decode")
    func decodeModelsResponse() throws {
        let json = Data("""
        {
            "object": "list",
            "data": [{
                "id": "gpt-4",
                "object": "model",
                "created": 1700000000,
                "owned_by": "openai"
            }]
        }
        """.utf8)
        let resp = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: json)
        #expect(resp.data.count == 1)
        #expect(resp.data[0].id == "gpt-4")
    }

    @Test("ModelsResponse decodes when object field is absent")
    func decodeModelsResponseMissingObject() throws {
        let json = Data("""
        {
            "data": [{
                "id": "openrouter/llama-3",
                "created": 1700000000
            }]
        }
        """.utf8)
        let resp = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: json)
        #expect(resp.object == "list")
        #expect(resp.data.count == 1)
        #expect(resp.data[0].id == "openrouter/llama-3")
        #expect(resp.data[0].object == "model")
        #expect(resp.data[0].ownedBy == "unknown")
    }

    @Test("ModelEntry decodes when object and owned_by fields are absent")
    func decodeModelEntryMissingFields() throws {
        let json = Data("""
        {
            "data": [{
                "id": "some-model"
            }]
        }
        """.utf8)
        let resp = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: json)
        #expect(resp.data[0].id == "some-model")
        #expect(resp.data[0].created == 0)
        #expect(resp.data[0].object == "model")
        #expect(resp.data[0].ownedBy == "unknown")
    }

    @Test("MessageContent text variant")
    func textContent() throws {
        let json = Data("""
        {"role": "user", "content": "Hello"}
        """.utf8)
        let msg = try JSONCoding.decode(OpenAIModels.ChatMessage.self, from: json)
        if case let .text(t) = msg.content {
            #expect(t == "Hello")
        } else {
            Issue.record("Expected .text content")
        }
    }

    @Test("ChatCompletionRequest decodes repetition_penalty")
    func decodeRepetitionPenalty() throws {
        let json = Data("""
        {
            "model": "gpt-4",
            "messages": [{"role": "user", "content": "Hello"}],
            "repetition_penalty": 1.3
        }
        """.utf8)
        let req = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: json)
        #expect(req.repetitionPenalty == 1.3)
    }

    @Test("ChatCompletionRequest repetition_penalty absent by default")
    func repetitionPenaltyAbsentByDefault() throws {
        let json = Data("""
        {
            "model": "gpt-4",
            "messages": [{"role": "user", "content": "Hello"}]
        }
        """.utf8)
        let req = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: json)
        #expect(req.repetitionPenalty == nil)
    }

    @Test("ChatCompletionRequest decodes presence_penalty and frequency_penalty")
    func decodePenalties() throws {
        let json = Data("""
        {
            "model": "gpt-4",
            "messages": [{"role": "user", "content": "Hello"}],
            "presence_penalty": 0.6,
            "frequency_penalty": 0.4
        }
        """.utf8)
        let req = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: json)
        #expect(req.presencePenalty == 0.6)
        #expect(req.frequencyPenalty == 0.4)
    }

    @Test("ChatCompletionRequest presence_penalty and frequency_penalty absent by default")
    func penaltiesAbsentByDefault() throws {
        let json = Data("""
        {
            "model": "gpt-4",
            "messages": [{"role": "user", "content": "Hello"}]
        }
        """.utf8)
        let req = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: json)
        #expect(req.presencePenalty == nil)
        #expect(req.frequencyPenalty == nil)
    }

    @Test("Usage includes prompt_tokens_details when cachedTokens > 0")
    func usageIncludesPromptTokensDetailsWhenCached() throws {
        let usage = OpenAIModels.Usage(
            promptTokens: 10,
            completionTokens: 5,
            totalTokens: 15,
            promptTokensDetails: .init(cachedTokens: 7)
        )
        let data = try JSONCoding.encode(usage)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"prompt_tokens_details\""))
        #expect(json.contains("\"cached_tokens\":7"))
    }

    @Test("Usage omits prompt_tokens_details when nil")
    func usageOmitsPromptTokensDetailsWhenNil() throws {
        let usage = OpenAIModels.Usage(promptTokens: 10, completionTokens: 5, totalTokens: 15)
        let data = try JSONCoding.encode(usage)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(!json.contains("prompt_tokens_details"))
    }

    @Test("Usage with prompt_tokens_details round-trips")
    func usageWithPromptTokensDetailsRoundTrips() throws {
        let usage = OpenAIModels.Usage(
            promptTokens: 10,
            completionTokens: 5,
            totalTokens: 15,
            promptTokensDetails: .init(cachedTokens: 7)
        )
        let data = try JSONCoding.encode(usage)
        let decoded = try JSONCoding.decode(OpenAIModels.Usage.self, from: data)
        #expect(decoded.promptTokensDetails?.cachedTokens == 7)
    }

    @Test("ChatCompletionRequest decodes draft_model")
    func chatCompletionRequestDecodesDraftModel() throws {
        let json = Data("""
        {
            "model": "gpt-4",
            "messages": [{"role": "user", "content": "Hello"}],
            "draft_model": "org/draft"
        }
        """.utf8)
        let req = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: json)
        #expect(req.draftModel == "org/draft")
    }

    @Test("ChatCompletionRequest decodes num_draft_tokens")
    func chatCompletionRequestDecodesNumDraftTokens() throws {
        let json = Data("""
        {
            "model": "gpt-4",
            "messages": [{"role": "user", "content": "Hello"}],
            "num_draft_tokens": 4
        }
        """.utf8)
        let req = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: json)
        #expect(req.numDraftTokens == 4)
    }

    @Test("ChatCompletionRequest draft fields are nil by default")
    func chatCompletionRequestDraftFieldsNilByDefault() throws {
        let json = Data("""
        {
            "model": "gpt-4",
            "messages": [{"role": "user", "content": "Hello"}]
        }
        """.utf8)
        let req = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: json)
        #expect(req.draftModel == nil)
        #expect(req.numDraftTokens == nil)
    }

    @Test("ChatCompletionRequest decodes logprobs and top_logprobs")
    func chatCompletionRequestDecodesLogprobsAndTopLogprobs() throws {
        let json = Data("""
        {
            "model": "gpt-4",
            "messages": [{"role": "user", "content": "Hello"}],
            "logprobs": true,
            "top_logprobs": 5
        }
        """.utf8)
        let req = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: json)
        #expect(req.logprobs == true)
        #expect(req.topLogprobs == 5)
    }

    @Test("ChatCompletionRequest logprobs and top_logprobs absent by default")
    func chatCompletionRequestLogprobsAbsentByDefault() throws {
        let json = Data("""
        {
            "model": "gpt-4",
            "messages": [{"role": "user", "content": "Hello"}]
        }
        """.utf8)
        let req = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: json)
        #expect(req.logprobs == nil)
        #expect(req.topLogprobs == nil)
    }

    @Test("TopLogprob encode/decode round-trip")
    func topLogprobRoundTrip() throws {
        let top = OpenAIModels.TopLogprob(token: "Hello", logprob: -0.5, bytes: [72, 101, 108, 108, 111])
        let data = try JSONCoding.encode(top)
        let decoded = try JSONCoding.decode(OpenAIModels.TopLogprob.self, from: data)
        #expect(decoded.token == "Hello")
        #expect(decoded.logprob == -0.5)
        #expect(decoded.bytes == [72, 101, 108, 108, 111])
    }

    @Test("TokenLogprob encode/decode round-trip")
    func tokenLogprobRoundTrip() throws {
        let token = OpenAIModels.TokenLogprob(
            token: "Hello",
            logprob: -0.5,
            bytes: nil,
            topLogprobs: [OpenAIModels.TopLogprob(token: "Hello", logprob: -0.5, bytes: nil)]
        )
        let data = try JSONCoding.encode(token)
        let decoded = try JSONCoding.decode(OpenAIModels.TokenLogprob.self, from: data)
        #expect(decoded.token == "Hello")
        #expect(decoded.logprob == -0.5)
        #expect(decoded.bytes == nil)
        #expect(decoded.topLogprobs.count == 1)
        #expect(decoded.topLogprobs.first?.token == "Hello")
    }

    @Test("ChoiceLogprobs encode/decode round-trip")
    func choiceLogprobsRoundTrip() throws {
        let cl = OpenAIModels.ChoiceLogprobs(content: [
            OpenAIModels.TokenLogprob(token: "Hi", logprob: -0.3, bytes: nil, topLogprobs: [])
        ])
        let data = try JSONCoding.encode(cl)
        let decoded = try JSONCoding.decode(OpenAIModels.ChoiceLogprobs.self, from: data)
        #expect(decoded.content?.count == 1)
        #expect(decoded.content?.first?.token == "Hi")
    }

    @Test("Choice with logprobs round-trip")
    func choiceWithLogprobsRoundTrip() throws {
        let choice = OpenAIModels.Choice(
            index: 0,
            message: OpenAIModels.ChatMessage(role: "assistant", content: .text("Hi")),
            finishReason: "stop",
            logprobs: OpenAIModels.ChoiceLogprobs(content: [
                OpenAIModels.TokenLogprob(token: "Hi", logprob: -0.3, bytes: nil, topLogprobs: [])
            ])
        )
        let data = try JSONCoding.encode(choice)
        let decoded = try JSONCoding.decode(OpenAIModels.Choice.self, from: data)
        #expect(decoded.logprobs?.content?.count == 1)
        #expect(decoded.logprobs?.content?.first?.token == "Hi")
    }

    @Test("ChunkChoice with logprobs round-trip")
    func chunkChoiceWithLogprobsRoundTrip() throws {
        let choice = OpenAIModels.ChunkChoice(
            index: 0,
            delta: OpenAIModels.Delta(content: "Hi"),
            finishReason: nil,
            logprobs: OpenAIModels.ChoiceLogprobs(content: [
                OpenAIModels.TokenLogprob(token: "Hi", logprob: -0.3, bytes: nil, topLogprobs: [])
            ])
        )
        let data = try JSONCoding.encode(choice)
        let decoded = try JSONCoding.decode(OpenAIModels.ChunkChoice.self, from: data)
        #expect(decoded.logprobs?.content?.count == 1)
        #expect(decoded.logprobs?.content?.first?.token == "Hi")
    }

    @Test("ToolChoice specific variant round-trip")
    func toolChoiceSpecificRoundTrip() throws {
        let request = OpenAIModels.ChatCompletionRequest(
            model: "gpt-4o",
            messages: [.init(role: "user", content: .text("Hello"))],
            sessionId: "session-123",
            topK: 32,
            minP: 0.2,
            tools: [.init(function: .init(name: "lookup", parameters: .object([:])))],
            toolChoice: .specific(.init(function: .init(name: "lookup")))
        )

        let data = try JSONCoding.encode(request)
        let decoded = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: data)

        if case let .specific(specific) = decoded.toolChoice {
            #expect(specific.function.name == "lookup")
        } else {
            Issue.record("Expected specific tool choice")
        }
        #expect(decoded.sessionId == "session-123")
        #expect(decoded.topK == 32)
        #expect(decoded.minP == 0.2)
    }

    @Test("EmbeddingRequest decodes string input")
    func embeddingRequestDecodesStringInput() throws {
        let json = Data(#"{"model":"embed-model","input":"hello","encoding_format":"float"}"#.utf8)
        let request = try JSONCoding.decode(OpenAIModels.EmbeddingRequest.self, from: json)
        #expect(request.model == "embed-model")
        #expect(request.encodingFormat == "float")
        #expect(request.input.values == ["hello"])
    }

    @Test("EmbeddingRequest decodes array input")
    func embeddingRequestDecodesArrayInput() throws {
        let json = Data(#"{"model":"embed-model","input":["a","b"]}"#.utf8)
        let request = try JSONCoding.decode(OpenAIModels.EmbeddingRequest.self, from: json)
        #expect(request.input.values == ["a", "b"])
    }

    @Test("EmbeddingResponse round-trips")
    func embeddingResponseRoundTrips() throws {
        let response = OpenAIModels.EmbeddingResponse(
            data: [
                .init(embedding: [0.1, 0.2], index: 0),
                .init(embedding: [0.3, 0.4], index: 1)
            ],
            model: "embed-model",
            usage: .init(promptTokens: 4, completionTokens: 0, totalTokens: 4)
        )
        let data = try JSONCoding.encode(response)
        let decoded = try JSONCoding.decode(OpenAIModels.EmbeddingResponse.self, from: data)
        #expect(decoded.model == "embed-model")
        #expect(decoded.data.count == 2)
        #expect(decoded.usage.totalTokens == 4)
    }

    @Test("ModelEntry decodes context_length from JSON")
    func modelEntryDecodesContextLength() throws {
        let json = Data("""
        {
            "data": [{
                "id": "openrouter/grok-4.3",
                "object": "model",
                "created": 1700000000,
                "owned_by": "openrouter",
                "context_length": 131072
            }]
        }
        """.utf8)
        let resp = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: json)
        #expect(resp.data[0].id == "openrouter/grok-4.3")
        #expect(resp.data[0].contextLength == 131_072)
    }

    @Test("ModelEntry contextLength is nil when JSON omits context_length")
    func modelEntryContextLengthAbsentByDefault() throws {
        let json = Data("""
        {
            "data": [{
                "id": "some-model",
                "owned_by": "llmserverplus"
            }]
        }
        """.utf8)
        let resp = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: json)
        #expect(resp.data[0].contextLength == nil)
    }

    @Test("ModelEntry encodes context_length when present, omits when nil")
    func modelEntryEncodesContextLengthConditionally() throws {
        let withContext = OpenAIModels.ModelEntry(
            id: "gpt-4",
            object: "model",
            created: 0,
            ownedBy: "openai",
            contextLength: 8192
        )
        let dataWith = try JSONCoding.encode(withContext)
        let jsonWith = try #require(String(data: dataWith, encoding: .utf8))
        #expect(jsonWith.contains("\"context_length\":8192"))

        let withoutContext = OpenAIModels.ModelEntry(id: "no-ctx")
        let dataWithout = try JSONCoding.encode(withoutContext)
        let jsonWithout = try #require(String(data: dataWithout, encoding: .utf8))
        #expect(!jsonWithout.contains("context_length"))
    }
}
