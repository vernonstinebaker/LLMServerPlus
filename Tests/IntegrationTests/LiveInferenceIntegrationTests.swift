import Foundation
import LLMServerModels
import Providers
import Testing

@Suite(.serialized)
struct LiveInferenceIntegrationTests {
    private var liveInferenceEnabled: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1"
    }

    private var executablePath: String? {
        guard liveInferenceEnabled else {
            return nil
        }

        if let explicit = ProcessInfo.processInfo.environment["LLMSERVERPLUS_XCODE_BINARY"] {
            return explicit
        }

        let derivedDataBinary = "/Volumes/EnvoyUltra/Programming/Swift/llmserverplus/.deriveddata-current/Build/Products/Debug/llmserverplus"
        return FileManager.default.fileExists(atPath: derivedDataBinary) ? derivedDataBinary : nil
    }

    private var frameworkPath: String? {
        guard liveInferenceEnabled else {
            return nil
        }

        if let explicit = ProcessInfo.processInfo.environment["LLMSERVERPLUS_XCODE_FRAMEWORKS"] {
            return explicit
        }

        let derivedDataFrameworks = "/Volumes/EnvoyUltra/Programming/Swift/llmserverplus/.deriveddata-current/Build/Products/Debug"
        return FileManager.default.fileExists(atPath: derivedDataFrameworks) ? derivedDataFrameworks : nil
    }

    private var swiftPMExecutablePath: String? {
        let candidates = [
            "/Volumes/EnvoyUltra/Programming/Swift/llmserverplus/.build/debug/llmserverplus",
            "/Volumes/EnvoyUltra/Programming/Swift/llmserverplus/.build/arm64-apple-macosx/debug/llmserverplus"
        ]
        return candidates.first(where: { FileManager.default.fileExists(atPath: $0) })
    }

    private var modelsDirectory: String {
        ProcessInfo.processInfo.environment["LLM_MODELS_DIR"] ?? "/Volumes/EnvoyUltra/models"
    }

    private var liveToolTranscriptEnabled: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_LIVE_TOOL_TRANSCRIPT_TESTS"] == "1"
    }

    private var remoteProviderTestsEnabled: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_REAL_REMOTE_PROVIDER_TESTS"] == "1"
    }

    private var swiftPMInferenceEnabled: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_SWIFTPM_INFERENCE_TESTS"] == "1"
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
        try await startServer(
            process: process,
            executablePath: executablePath,
            frameworkPath: frameworkPath,
            port: serverPort,
            logURL: logURL
        )
        defer {
            if process.isRunning {
                stopServer(process)
            }
        }

        let modelsURL = try #require(URL(string: "http://127.0.0.1:\(serverPort)/v1/models"))
        let (modelsData, modelsResponse) = try await URLSession.shared.data(from: modelsURL)
        let modelsHTTP = try #require(modelsResponse as? HTTPURLResponse)
        #expect(modelsHTTP.statusCode == 200)

        let models = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: modelsData)
        let phiModel = try #require(models.data.first { $0.id == "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit" }?
            .id)

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(serverPort)/v1/chat/completions")))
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
        let content: String = switch chat.choices.first?.message.content {
        case let .text(text):
            text
        case let .parts(parts):
            parts.compactMap(\.text).joined(separator: "\n")
        case .none:
            ""
        }
        #expect(!content.isEmpty)

        stopServer(process)
    }

    @Test("xcode built server preserves tool transcript follow-up context")
    func liveToolTranscriptFollowUp() async throws {
        guard
            liveToolTranscriptEnabled,
            let executablePath,
            let frameworkPath else
        {
            return
        }

        let serverPort = 18083
        let process = Process()
        try await startServer(
            process: process,
            executablePath: executablePath,
            frameworkPath: frameworkPath,
            port: serverPort
        )
        defer { stopServer(process) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(serverPort)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit",
            messages: [
                .init(role: "system", content: .text("Use tool results as authoritative. Reply briefly.")),
                .init(role: "user", content: .text("What is the weather?")),
                .init(role: "assistant", content: .text(""), toolCalls: [
                    .init(
                        id: "call_weather",
                        function: .init(name: "lookup_weather", arguments: #"{"city":"San Francisco"}"#)
                    )
                ]),
                .init(
                    role: "tool",
                    content: .text("San Francisco weather: sunny and 68F."),
                    toolCallId: "call_weather"
                ),
                .init(role: "user", content: .text("Answer the original question in one short sentence."))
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

    @Test("xcode built server streams local model tokens")
    func liveInferenceStreamingSmoke() async throws {
        guard let executablePath, let frameworkPath else {
            return
        }

        let serverPort = 18084
        let process = Process()
        try await startServer(
            process: process,
            executablePath: executablePath,
            frameworkPath: frameworkPath,
            port: serverPort
        )
        defer { stopServer(process) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(serverPort)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit",
            messages: [.init(role: "user", content: .text("Reply with the single word OK."))],
            maxTokens: 8,
            temperature: 0,
            stream: true
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let body = try #require(String(data: data, encoding: .utf8))
        #expect(http.statusCode == 200)
        #expect(body.contains("data: "))
        #expect(body.contains("[DONE]"))
    }

    @Test("xcode built server supports three-turn session reuse")
    func liveSessionReuseSmoke() async throws {
        guard let executablePath, let frameworkPath else {
            return
        }

        let serverPort = 18086
        let process = Process()
        try await startServer(
            process: process,
            executablePath: executablePath,
            frameworkPath: frameworkPath,
            port: serverPort
        )
        defer { stopServer(process) }

        let sessionID = "live-session-reuse"
        let model = "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit"
        let prompts = [
            "Reply with the single word OK.",
            "Now reply with the single word STILL.",
            "Now reply with the single word FINAL."
        ]

        for prompt in prompts {
            let response = try await completeChat(
                port: serverPort,
                request: OpenAIModels.ChatCompletionRequest(
                    model: model,
                    messages: [.init(role: "user", content: .text(prompt))],
                    sessionId: sessionID,
                    maxTokens: 8,
                    temperature: 0
                )
            )
            let content = textContent(from: response.choices.first?.message.content)
            #expect(!content.isEmpty)
            try await assertServerResponsive(port: serverPort)
        }
    }

    @Test("xcode built server attributes cached tokens on a tool-bearing session")
    func liveToolSessionReuseAttributesCachedTokens() async throws {
        guard let executablePath, let frameworkPath else {
            return
        }

        let serverPort = 18095
        let process = Process()
        try await startServer(
            process: process,
            executablePath: executablePath,
            frameworkPath: frameworkPath,
            port: serverPort
        )
        defer { stopServer(process) }

        let sessionID = "live-tool-session"
        let model = "mlx-community/Qwen3.8-27B-4bit"
        let tools = [OpenAIModels.ToolDefinition(function: .init(
            name: "read_dms",
            description: "Read a value from the DMS store by key.",
            parameters: nil
        ))]

        let firstMessages = [
            OpenAIModels.ChatMessage(
                role: "system",
                content: .text("You must call tools when asked to.")
            ),
            OpenAIModels.ChatMessage(
                role: "user",
                content: .text("Use the read_dms tool with key \"alpha\" now. Do not answer in words.")
            )
        ]
        let first = try await completeChat(
            port: serverPort,
            request: OpenAIModels.ChatCompletionRequest(
                model: model,
                messages: firstMessages,
                sessionId: sessionID,
                maxTokens: 32,
                temperature: 0,
                tools: tools
            )
        )
        let emittedCall = try #require(
            first.choices.first?.message.toolCalls?.first,
            "turn 1 must emit a tool call"
        )

        let secondMessages = firstMessages + [
            OpenAIModels.ChatMessage(
                role: "assistant",
                content: .text(""),
                toolCalls: [emittedCall]
            ),
            OpenAIModels.ChatMessage(
                role: "tool",
                content: .text("{\"status\": \"ok\", \"value\": \"bern-42\"}"),
                name: emittedCall.function.name,
                toolCallId: emittedCall.id
            ),
            OpenAIModels.ChatMessage(
                role: "user",
                content: .text("The tool returned a value. Now reply with the single word DONE.")
            )
        ]
        let second = try await completeChat(
            port: serverPort,
            request: OpenAIModels.ChatCompletionRequest(
                model: model,
                messages: secondMessages,
                sessionId: sessionID,
                maxTokens: 16,
                temperature: 0,
                tools: tools
            )
        )
        let turn2Cached = second.usage?.promptTokensDetails?.cachedTokens ?? 0
        #expect(turn2Cached > 0, "turn 2 of a tool-bearing session must attribute a reused prefix")

        let doneText = textContent(from: second.choices.first?.message.content)
        #expect(!doneText.isEmpty, "turn 2 must answer in words after the tool result")
        try await assertServerResponsive(port: serverPort)
    }

    @Test("stateless tool-bearing request delivers structured calls without leaking reasoning")
    func liveStatelessToolRequestStaysOnDirectPath() async throws {
        guard let executablePath, let frameworkPath else {
            return
        }

        let serverPort = 18097
        let process = Process()
        try await startServer(
            process: process,
            executablePath: executablePath,
            frameworkPath: frameworkPath,
            port: serverPort
        )
        defer { stopServer(process) }

        // No session_id, no user: this shape must ride the direct generation
        // path (full handler stack — reasoning segmentation + tool parsing),
        // not the BatchEngine detokenizer, which would leak the think block
        // and the framed call into raw content (live capture 2026-11-06).
        // Qwen3.8 resolves a reasoningConfig (the capture model); Phi does
        // not, so the no-leak assertion only holds for Qwen here.
        let model = "mlx-community/Qwen3.8-27B-4bit"
        let response = try await completeChat(
            port: serverPort,
            request: OpenAIModels.ChatCompletionRequest(
                model: model,
                messages: [
                    .init(role: "user", content: .text("Call the read_dms tool now with key \"alpha\"."))
                ],
                maxTokens: 256,
                temperature: 0,
                tools: [OpenAIModels.ToolDefinition(function: .init(
                    name: "read_dms",
                    description: "Read a value from the DMS store by key.",
                    parameters: nil
                ))],
                includeReasoning: true
            )
        )
        let message = response.choices.first?.message
        let content = textContent(from: message?.content)
        #expect(message?.toolCalls?.isEmpty == false, "stateless tool request must deliver a structured call")
        #expect(!content.contains("</think>"), "the think block must not leak into content")
        #expect(!content.contains("<tool_call>"), "the framed tool call must not leak into content")
        try await assertServerResponsive(port: serverPort)
    }

    @Test("two agents with distinct session ids do not share a prefix")
    func liveTwoAgentsWithDistinctSessionIdsDoNotShare() async throws {
        guard let executablePath, let frameworkPath else {
            return
        }

        let serverPort = 18096
        let process = Process()
        try await startServer(
            process: process,
            executablePath: executablePath,
            frameworkPath: frameworkPath,
            port: serverPort
        )
        defer { stopServer(process) }

        let model = "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit"
        let tools = [OpenAIModels.ToolDefinition(function: .init(
            name: "read_dms",
            description: "Read a value from the DMS store by key.",
            parameters: nil
        ))]

        for sessionID in ["live-agent-miner1", "live-agent-miner2"] {
            let response = try await completeChat(
                port: serverPort,
                request: OpenAIModels.ChatCompletionRequest(
                    model: model,
                    messages: [
                        .init(
                            role: "user",
                            content: .text("Session \(sessionID): reply with the single word HELLO.")
                        )
                    ],
                    sessionId: sessionID,
                    maxTokens: 16,
                    temperature: 0,
                    tools: tools
                )
            )
            let content = textContent(from: response.choices.first?.message.content)
            #expect(!content.isEmpty)
            let cached = response.usage?.promptTokensDetails?.cachedTokens ?? 0
            #expect(cached == 0, "turn 1 of a fresh session must not report a cached prefix")
        }
        try await assertServerResponsive(port: serverPort)
    }

    @Test("xcode built server survives hybrid three-turn session reuse")
    func liveHybridSessionReuseSmoke() async throws {
        guard let executablePath, let frameworkPath else {
            return
        }

        let serverPort = 18087
        let process = Process()
        try await startServer(
            process: process,
            executablePath: executablePath,
            frameworkPath: frameworkPath,
            port: serverPort
        )
        defer { stopServer(process) }

        let sessionID = "live-hybrid-session"
        let model = "mlx-community/Qwen3.6-27B-4bit"
        let prompts = [
            "In one sentence, explain what a transformer does well.",
            "In one sentence, explain what a state-space model does well.",
            "In one sentence, explain why a hybrid model can be useful."
        ]

        for prompt in prompts {
            let response = try await completeChat(
                port: serverPort,
                request: OpenAIModels.ChatCompletionRequest(
                    model: model,
                    messages: [.init(role: "user", content: .text(prompt))],
                    sessionId: sessionID,
                    maxTokens: 24,
                    temperature: 0
                )
            )
            let content = textContent(from: response.choices.first?.message.content)
            #expect(!content.isEmpty)
            try await assertServerResponsive(port: serverPort)
        }
    }

    @Test("xcode built stress command succeeds for a local model")
    func liveStressCommandSmoke() throws {
        guard let executablePath, let frameworkPath else {
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = [
            "stress",
            "--models-dir", modelsDirectory,
            "--cooldown", "0",
            "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit"
        ]
        process.environment = ProcessInfo.processInfo.environment.merging([
            "DYLD_FRAMEWORK_PATH": frameworkPath,
            "DYLD_LIBRARY_PATH": frameworkPath
        ]) { _, new in new }

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        try process.run()
        process.waitUntilExit()

        let output = try #require(String(data: outputPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8))
        #expect(process.terminationStatus == 0)
        #expect(output.contains("[stress] lmstudio-community/Phi-4-mini-reasoning-MLX-4bit: ok"))
    }

    @Test("swiftpm cli stress command succeeds for a local model")
    func swiftPMStressCommandSmoke() throws {
        guard swiftPMInferenceEnabled, let swiftPMExecutablePath, let frameworkPath else {
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: swiftPMExecutablePath)
        process.arguments = [
            "stress",
            "--models-dir", modelsDirectory,
            "--cooldown", "0",
            "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit"
        ]
        process.environment = ProcessInfo.processInfo.environment.merging([
            "DYLD_FRAMEWORK_PATH": frameworkPath,
            "DYLD_LIBRARY_PATH": frameworkPath
        ]) { _, new in new }

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        try process.run()
        process.waitUntilExit()

        let output = try #require(String(data: outputPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8))
        #expect(process.terminationStatus == 0)
        #expect(output.contains("[stress] lmstudio-community/Phi-4-mini-reasoning-MLX-4bit: ok"))
    }

    @Test("xcode built server proxies OpenRouter free model when enabled")
    func liveOpenRouterProxySmoke() async throws {
        guard
            remoteProviderTestsEnabled,
            let executablePath,
            let frameworkPath else
        {
            return
        }

        let apiKey = try #require(ProcessInfo.processInfo.environment["LLMSERVERPLUS_OPENROUTER_API_KEY"])
        let model = ProcessInfo.processInfo.environment["LLMSERVERPLUS_OPENROUTER_MODEL"] ?? "meta-llama/llama-3.3-8b-instruct:free"
        let configDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "llmserverplus-live-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: configDirectory)
        }

        let config = ServerConfig(
            port: 18085,
            modelsDirectory: modelsDirectory,
            providers: [
                .custom(name: "openrouter", baseURL: "https://openrouter.ai/api/v1", apiKey: apiKey)
            ]
        )
        try config.save(to: configDirectory.appendingPathComponent("config.json").path)

        let process = Process()
        try await startServer(
            process: process,
            executablePath: executablePath,
            frameworkPath: frameworkPath,
            port: 18085,
            extraEnvironment: ["LLMSERVERPLUS_CONFIG_DIR": configDirectory.path]
        )
        defer { stopServer(process) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:18085/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "openrouter/\(model)",
            messages: [.init(role: "user", content: .text("Reply with the single word OK."))],
            maxTokens: 16,
            temperature: 0
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == 200)

        let chat = try JSONCoding.decode(OpenAIModels.ChatCompletionResponse.self, from: data)
        let content = textContent(from: chat.choices.first?.message.content)
        #expect(!content.isEmpty)
    }

    @Test("xcode built server proxies infini-ai Anthropic-format model when enabled")
    func liveInfiniAIAnthropicProxySmoke() async throws {
        guard
            remoteProviderTestsEnabled,
            let executablePath,
            let frameworkPath else
        {
            return
        }

        let apiKey = try #require(ProcessInfo.processInfo.environment["LLMSERVERPLUS_INFINI_API_KEY"])
        let model = ProcessInfo.processInfo.environment["LLMSERVERPLUS_INFINI_MODEL"] ?? "deepseek-v3"
        let serverPort = 18088
        let configDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "llmserverplus-infini-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: configDirectory) }

        let config = ServerConfig(
            port: serverPort,
            modelsDirectory: modelsDirectory,
            providers: [
                RemoteProviderConfig(name: "anthropic", baseURL: "https://cloud.infini-ai.com/maas/v1", apiKey: apiKey)
            ]
        )
        try config.save(to: configDirectory.appendingPathComponent("config.json").path)

        let process = Process()
        try await startServer(
            process: process,
            executablePath: executablePath,
            frameworkPath: frameworkPath,
            port: serverPort,
            extraEnvironment: ["LLMSERVERPLUS_CONFIG_DIR": configDirectory.path]
        )
        defer { stopServer(process) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(serverPort)/v1/messages")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "anthropic/\(model)",
            maxTokens: 16,
            messages: [.init(role: "user", content: .text("Reply with the single word OK."))]
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == 200)

        let chat = try JSONCoding.decode(AnthropicModels.MessagesResponse.self, from: data)
        let content: String = switch chat.content.first {
        case let .text(block): block.text
        default: ""
        }
        #expect(!content.isEmpty)
    }

    @Test("xcode built server streams infini-ai Anthropic-format model when enabled")
    func liveInfiniAIAnthropicStreamSmoke() async throws {
        guard
            remoteProviderTestsEnabled,
            let executablePath,
            let frameworkPath else
        {
            return
        }

        let apiKey = try #require(ProcessInfo.processInfo.environment["LLMSERVERPLUS_INFINI_API_KEY"])
        let model = ProcessInfo.processInfo.environment["LLMSERVERPLUS_INFINI_MODEL"] ?? "deepseek-v3"
        let serverPort = 18089
        let configDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "llmserverplus-infini-stream-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: configDirectory) }

        let config = ServerConfig(
            port: serverPort,
            modelsDirectory: modelsDirectory,
            providers: [
                RemoteProviderConfig(name: "anthropic", baseURL: "https://cloud.infini-ai.com/maas/v1", apiKey: apiKey)
            ]
        )
        try config.save(to: configDirectory.appendingPathComponent("config.json").path)

        let process = Process()
        try await startServer(
            process: process,
            executablePath: executablePath,
            frameworkPath: frameworkPath,
            port: serverPort,
            extraEnvironment: ["LLMSERVERPLUS_CONFIG_DIR": configDirectory.path]
        )
        defer { stopServer(process) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(serverPort)/v1/messages")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "anthropic/\(model)",
            maxTokens: 16,
            messages: [.init(role: "user", content: .text("Reply with the single word OK."))],
            stream: true
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let body = try #require(String(data: data, encoding: .utf8))
        #expect(http.statusCode == 200)
        #expect(body.contains("content_block_delta"))
        #expect(body.contains("message_stop"))
    }

    private func startServer(
        process: Process,
        executablePath: String,
        frameworkPath: String,
        port: Int,
        logURL: URL? = nil,
        extraEnvironment: [String: String] = [:]
    ) async throws {
        await stopServerIfReachable(port: port)
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ["serve", "--port", String(port), "--models-dir", modelsDirectory]
        let configDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "llmserverplus-live-"
        )
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        process.environment = ProcessInfo.processInfo.environment.merging([
            "DYLD_FRAMEWORK_PATH": frameworkPath,
            "DYLD_LIBRARY_PATH": frameworkPath,
            "LLMSERVERPLUS_CONFIG_DIR": configDirectory.path
        ].merging(extraEnvironment) { _, new in new }) { _, new in new }

        if let logURL {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
            let logHandle = try FileHandle(forWritingTo: logURL)
            process.standardOutput = logHandle
            process.standardError = logHandle
        } else {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        }
        try process.run()
        try await waitForServerReady(port: port)
    }

    private func waitForServerReady(port: Int) async throws {
        let url = try #require(URL(string: "http://127.0.0.1:\(port)/v1/models"))
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            do {
                let (_, response) = try await URLSession.shared.data(from: url)
                if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                    return
                }
            } catch {}
            try await Task.sleep(for: .milliseconds(250))
        }
        Issue.record("Timed out waiting for server readiness on port \(port)")
    }

    private func completeChat(
        port: Int,
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        var urlRequest = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONCoding.encode(request)

        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        let http = try #require(response as? HTTPURLResponse)
        if http.statusCode != 200, let body = String(data: data, encoding: .utf8) {
            Issue.record("chat completion failed with HTTP \(http.statusCode): \(body)")
        }
        #expect(http.statusCode == 200)
        return try JSONCoding.decode(OpenAIModels.ChatCompletionResponse.self, from: data)
    }

    private func assertServerResponsive(port: Int) async throws {
        let url = try #require(URL(string: "http://127.0.0.1:\(port)/v1/models"))
        let (_, response) = try await URLSession.shared.data(from: url)
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == 200)
    }

    private func stopServerIfReachable(port: Int) async {
        guard let shutdownURL = URL(string: "http://127.0.0.1:\(port)/v1/shutdown") else {
            return
        }

        var request = URLRequest(url: shutdownURL)
        request.httpMethod = "POST"
        _ = try? await URLSession.shared.data(for: request)
    }

    private func stopServer(_ process: Process) {
        if let port = processPort(for: process) {
            sendShutdownSignal(port: port)
        }

        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
    }

    private func processPort(for process: Process) -> Int? {
        guard
            process.isRunning, let args = process.arguments, let portIndex = args.firstIndex(of: "--port"),
            portIndex + 1 < args.count else
        {
            return nil
        }

        return Int(args[portIndex + 1])
    }

    private func sendShutdownSignal(port: Int) {
        guard let shutdownURL = URL(string: "http://127.0.0.1:\(port)/v1/shutdown") else {
            return
        }

        var request = URLRequest(url: shutdownURL)
        request.httpMethod = "POST"
        let semaphore = DispatchSemaphore(value: 0)
        let task = URLSession.shared.dataTask(with: request) { _, _, _ in
            semaphore.signal()
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + 2)
    }

    private func textContent(from content: OpenAIModels.MessageContent?) -> String {
        switch content {
        case let .text(text):
            text
        case let .parts(parts):
            parts.compactMap(\.text).joined(separator: "\n")
        case .none:
            ""
        }
    }
}
