import Foundation
import LLMServerModels
import Testing

struct ModelCapabilitiesDecodingTests {
    @Test("Vendor-shaped capabilities decode with nested tool/reasoning mapping")
    func decodesVendorShape() throws {
        let json = Data("""
        {
            "tools": {"supported": true},
            "reasoning": {"supported": true, "effort": ["low", "high"]},
            "structured_output": true
        }
        """.utf8)
        let caps = try JSONCoding.decode(ModelCapabilities.self, from: json)
        #expect(caps.textGeneration)
        #expect(caps.toolCalling)
        #expect(caps.thinking)
        #expect(!caps.visionInput)
        #expect(!caps.embeddings)
        #expect(caps.speculativeDecoding)
        #expect(caps.kvQuantization)
        #expect(caps.unsupportedReason == nil)
    }

    @Test("Canonical keys win over nested vendor keys")
    func canonicalKeysWin() throws {
        let json = Data("""
        {"tool_calling": false, "thinking": false, "tools": {"supported": true}, "reasoning": {"supported": true}}
        """.utf8)
        let caps = try JSONCoding.decode(ModelCapabilities.self, from: json)
        #expect(!caps.toolCalling)
        #expect(!caps.thinking)
    }

    @Test("Empty or absent capability objects decode with defaults")
    func defaultsWhenEmpty() throws {
        let empty = try JSONCoding.decode(ModelCapabilities.self, from: Data("{}".utf8))
        #expect(empty.textGeneration)
        #expect(!empty.toolCalling)
        #expect(!empty.thinking)

        let unsupported = try JSONCoding.decode(ModelCapabilities.self, from: Data(#"{"supported": true}"#.utf8))
        #expect(unsupported.textGeneration)
    }

    @Test("Capabilities round-trip losslessly")
    func roundTrip() throws {
        let original = ModelCapabilities(
            textGeneration: true,
            visionInput: true,
            embeddings: true,
            toolCalling: true,
            thinking: true,
            speculativeDecoding: false,
            kvQuantization: false,
            foundationModelsEligible: true,
            coreAIEligible: true,
            unsupportedReason: "test"
        )
        let decoded = try JSONCoding.decode(ModelCapabilities.self, from: JSONCoding.encode(original))
        #expect(decoded == original)
    }

    @Test("ModelEntry falls back to limit.context")
    func contextLengthFromLimit() throws {
        let json = Data("""
        {"id": "glm-5.3-flash", "object": "model", "created": 1795525347, "owned_by": "opencode",
         "limit": {"context": 1000000, "output": 131072}}
        """.utf8)
        let entry = try JSONCoding.decode(OpenAIModels.ModelEntry.self, from: json)
        #expect(entry.contextLength == 1_000_000)
    }

    @Test("ModelEntry prefers context_length over limit.context")
    func contextLengthPrecedence() throws {
        let json = Data("""
        {"id": "m", "context_length": 8192, "limit": {"context": 1000000}}
        """.utf8)
        let entry = try JSONCoding.decode(OpenAIModels.ModelEntry.self, from: json)
        #expect(entry.contextLength == 8192)
    }

    @Test("OpenCode Go model list decodes all entries")
    func decodesOpenCodeGoModelList() throws {
        let json = Data("""
        {
          "object": "list",
          "data": [
            {
              "id": "glm-5.3-flash",
              "object": "model",
              "created": 1795525347,
              "owned_by": "opencode",
              "name": "GLM 5.3 Flash",
              "limit": {"context": 1000000, "output": 131072},
              "capabilities": {
                "tools": {"supported": true},
                "reasoning": {"supported": true, "effort": ["low", "high"]},
                "structured_output": true
              }
            },
            {
              "id": "deepseek-v4.1-flash",
              "object": "model",
              "created": 1795525347,
              "owned_by": "opencode",
              "limit": {"context": 1000000}
            }
          ]
        }
        """.utf8)
        let response = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: json)
        #expect(response.data.count == 2)
        #expect(response.data[0].id == "glm-5.3-flash")
        #expect(response.data[0].contextLength == 1_000_000)
        #expect(response.data[0].capabilities?.toolCalling == true)
        #expect(response.data[0].capabilities?.thinking == true)
        #expect(response.data[1].capabilities == nil)
    }
}
