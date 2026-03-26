import Foundation
import Testing
import LLMServerModels

@Suite("Live Inference Integration Tests")
struct LiveInferenceIntegrationTests {
    private var executablePath: String? {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_XCODE_BINARY"]
    }

    private var frameworkPath: String? {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_XCODE_FRAMEWORKS"]
    }

    private var modelsDirectory: String {
        ProcessInfo.processInfo.environment["LLM_MODELS_DIR"] ?? "/Volumes/EnvoyUltra/models"
    }

    private var liveToolTranscriptEnabled: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_LIVE_TOOL_TRANSCRIPT_TESTS"] == "1"
    }

    @Test("xcode built server can run live local inference")
    func liveInferenceSmoke() async throws {
        guard let executablePath, let frameworkPath else {
            return
        }

        let serverPort = 18082
        let logURL = FileManager.default.temporaryDirectory.appendingPathComponent("llmserverplus-live-inference.log")
        try? FileManager.default.removeItem(at: logURL)

        let process = Process()
        let outputPipe = try await startServer(process: process, executablePath: executablePath, frameworkPath: frameworkPath, port: serverPort)
        defer { stopServer(process) }

        let modelsURL = try #require(URL(string: "http://127.0.0.1:\(serverPort)/v1/models"))
        let (modelsData, modelsResponse) = try await URLSession.shared.data(from: modelsURL)
        let modelsHTTP = try #require(modelsResponse as? HTTPURLResponse)
        #expect(modelsHTTP.statusCode == 200)

        let models = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: modelsData)
        let phiModel = try #require(models.data.first { $0.id == "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit" }?.id)

        var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(serverPort)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: phiModel,
            messages: [.init(role: "user", content: .text("Reply with the single word OK."))],
            maxTokens: 8,
            temperature: 0
        ))

        let (chatData, chatResponse) = try await URLSession.shared.data(for: request)
        let chatHTTP = try #require(chatResponse as? HTTPURLResponse)
        #expect(chatHTTP.statusCode == 200)

        let chat = try JSONCoding.decode(OpenAIModels.ChatCompletionResponse.self, from: chatData)
        let content: String
        switch chat.choices.first?.message.content {
        case .text(let text):
            content = text
        case .parts(let parts):
            content = parts.compactMap(\.text).joined(separator: "\n")
        case .none:
            content = ""
        }
        #expect(!content.isEmpty)

        let logData = outputPipe.fileHandleForReading.readDataToEndOfFile()
        try logData.write(to: logURL)
    }

    @Test("xcode built server preserves tool transcript follow-up context")
    func liveToolTranscriptFollowUp() async throws {
        guard liveToolTranscriptEnabled,
              let executablePath,
              let frameworkPath else {
            return
        }

        let serverPort = 18083
        let process = Process()
        _ = try await startServer(process: process, executablePath: executablePath, frameworkPath: frameworkPath, port: serverPort)
        defer { stopServer(process) }

        var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(serverPort)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit",
            messages: [
                .init(role: "system", content: .text("Use tool results as authoritative. Reply briefly.")),
                .init(role: "user", content: .text("What is the weather?")),
                .init(role: "assistant", content: .text(""), toolCalls: [
                    .init(id: "call_weather", function: .init(name: "lookup_weather", arguments: #"{"city":"San Francisco"}"#))
                ]),
                .init(role: "tool", content: .text("San Francisco weather: sunny and 68F."), toolCallId: "call_weather"),
                .init(role: "user", content: .text("Answer the original question in one short sentence.")),
            ],
            maxTokens: 24,
            temperature: 0
        ))

        let (chatData, chatResponse) = try await URLSession.shared.data(for: request)
        let chatHTTP = try #require(chatResponse as? HTTPURLResponse)
        #expect(chatHTTP.statusCode == 200)

        let chat = try JSONCoding.decode(OpenAIModels.ChatCompletionResponse.self, from: chatData)
        let content = textContent(from: chat.choices.first?.message.content)
        #expect(content.localizedCaseInsensitiveContains("sunny") || content.localizedCaseInsensitiveContains("68"))
    }

    private func startServer(
        process: Process,
        executablePath: String,
        frameworkPath: String,
        port: Int
    ) async throws -> Pipe {
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ["serve", "--port", String(port), "--models-dir", modelsDirectory]
        process.environment = ProcessInfo.processInfo.environment.merging([
            "DYLD_FRAMEWORK_PATH": frameworkPath,
            "DYLD_LIBRARY_PATH": frameworkPath,
        ]) { _, new in new }

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        try process.run()
        try await Task.sleep(for: .seconds(8))
        return outputPipe
    }

    private func stopServer(_ process: Process) {
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
    }

    private func textContent(from content: OpenAIModels.MessageContent?) -> String {
        switch content {
        case .text(let text):
            return text
        case .parts(let parts):
            return parts.compactMap(\.text).joined(separator: "\n")
        case .none:
            return ""
        }
    }
}
