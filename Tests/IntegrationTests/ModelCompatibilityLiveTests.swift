import Foundation
import LLMServerModels
import Testing

@Suite("Model compatibility live regression", .serialized)
struct ModelCompatibilityLiveTests {
    /// Ornith 1.5 35B-A3B is excluded on purpose: the published checkpoint is
    /// unquantized bfloat16 (~65 GB) and cannot run inside this host's 64 GB of
    /// physical memory. It is a supported `qwen3_5_moe` architecture, so it is
    /// a host-capacity exclusion rather than a compatibility exclusion.
    static let modelIDs = [
        "mlx-community/gemma-4-12B-it-8bit",
        "mlx-community/Muse-Glimmer-30B-4bit",
        "mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit"
    ]

    private var modelRoot: String? {
        let value = ProcessInfo.processInfo.environment["LLMSERVERPLUS_MODEL_ROOT"]
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    private var liveBaseURL: URL {
        let raw = ProcessInfo.processInfo.environment["LLMSERVERPLUS_LIVE_BASE_URL"]
            ?? "http://127.0.0.1:5802"
        return URL(string: raw) ?? URL(string: "http://127.0.0.1:5802")!
    }

    @Test("compatibility matrix encodes the three repaired local model IDs")
    func matrixEncodesExactLocalModelIDs() throws {
        for modelID in Self.modelIDs {
            let request = OpenAIModels.ChatCompletionRequest(
                model: modelID,
                messages: [.init(role: "user", content: .text("Reply with the single word OK."))],
                maxTokens: 8,
                temperature: 0
            )
            let data = try JSONCoding.encode(request)
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            #expect(object?["model"] as? String == modelID)
        }
    }

    @Test("Gemma image request encodes a multimodal content part")
    func gemmaImageRequestEncodesMultimodalPart() throws {
        let request = OpenAIModels.ChatCompletionRequest(
            model: "mlx-community/gemma-4-12B-it-8bit",
            messages: [.init(role: "user", content: .parts([
                .init(type: "text", text: "Describe this image in one word."),
                .init(
                    type: "image_url",
                    imageUrl: .init(url: Self.tinyPNGDataURL)
                )
            ]))],
            maxTokens: 16,
            temperature: 0
        )
        let data = try JSONCoding.encode(request)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"type\":\"image_url\""))
        #expect(json.contains("data:image/png;base64,"))
    }

    @Test(
        "live /v1/chat/completions returns text for restored models",
        arguments: modelIDs
    )
    func liveChatCompletionsReturnText(modelID: String) async throws {
        guard let modelRoot else { return }
        let modelPath = (modelRoot as NSString).appendingPathComponent(modelID)
        try #require(
            FileManager.default.fileExists(atPath: modelPath),
            "Missing local model at \(modelPath)"
        )

        let response = try await postChat(
            OpenAIModels.ChatCompletionRequest(
                model: modelID,
                messages: [.init(role: "user", content: .text("Reply with the single word OK."))],
                maxTokens: 16,
                temperature: 0
            )
        )
        #expect(response.statusCode == 200)
        #expect(!response.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    @Test("live Gemma image request returns assistant text")
    func liveGemmaImageRequestReturnsText() async throws {
        guard let modelRoot else { return }
        let modelID = "mlx-community/gemma-4-12B-it-8bit"
        let modelPath = (modelRoot as NSString).appendingPathComponent(modelID)
        try #require(FileManager.default.fileExists(atPath: modelPath))

        let models = try await listModels()
        let gemma = try #require(models.first { $0.id == modelID })
        guard gemma.capabilities?.visionInput == true else { return }

        let response = try await postChat(
            OpenAIModels.ChatCompletionRequest(
                model: modelID,
                messages: [.init(role: "user", content: .parts([
                    .init(type: "text", text: "Describe this image in one word."),
                    .init(type: "image_url", imageUrl: .init(url: Self.tinyPNGDataURL))
                ]))],
                maxTokens: 16,
                temperature: 0
            )
        )
        #expect(response.statusCode == 200)
        #expect(!response.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func listModels() async throws -> [OpenAIModels.ModelEntry] {
        let url = liveBaseURL.appending(path: "/v1/models")
        let (data, response) = try await URLSession.shared.data(from: url)
        let http = try #require(response as? HTTPURLResponse)
        try #require(http.statusCode == 200)
        return try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: data).data
    }

    private func postChat(
        _ request: OpenAIModels.ChatCompletionRequest
    ) async throws -> (statusCode: Int, text: String) {
        var urlRequest = URLRequest(url: liveBaseURL.appending(path: "/v1/chat/completions"))
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.timeoutInterval = 600
        urlRequest.httpBody = try JSONCoding.encode(request)

        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        let http = try #require(response as? HTTPURLResponse)
        let chat = try? JSONCoding.decode(OpenAIModels.ChatCompletionResponse.self, from: data)
        let text: String = switch chat?.choices.first?.message.content {
        case let .text(value):
            value
        case let .parts(parts):
            parts.compactMap(\.text).joined(separator: "\n")
        case .none:
            ""
        }
        return (http.statusCode, text)
    }

    private static let tinyPNGDataURL =
        "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
}
