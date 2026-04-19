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
}
