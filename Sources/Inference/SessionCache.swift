import Foundation
import LLMServerModels
@preconcurrency import MLXLMCommon

struct SessionStreamRequest {
    let key: String
    let container: ModelContainer
    let incoming: [OpenAIModels.ChatMessage]
    let parameters: GenerateParameters
    let additionalContext: [String: any Sendable]?
    let tools: [[String: any Sendable]]?
}

/// Owns one `ChatSession` per `(model, session id)` so a multi-turn client can
/// reuse the KV prefix the previous turn left in the cache.
actor SessionCache {
    private struct UncheckedChatSession: @unchecked Sendable {
        let value: ChatSession
    }

    private struct Entry {
        let session: UncheckedChatSession
        var history: [SessionMessageSignature]
        var pendingSuffix: [SessionMessageSignature]
        var lastUsed: Date
        var busy: Bool
    }

    private var entries: [String: Entry] = [:]
    private let maxEntries: Int
    private(set) var lastReuse = false
    private(set) var lastOutcome = "none"

    init(maxEntries: Int) {
        self.maxEntries = max(1, maxEntries)
    }

    static func key(modelName: String, sessionId: String) -> String {
        "\(modelName)|\(sessionId)"
    }

    static func signature(for message: OpenAIModels.ChatMessage) -> SessionMessageSignature {
        let mapped = mapOpenAIChatToMLX([message])[0]
        return SessionMessageSignature(
            role: message.role,
            content: message.textContent,
            imageCount: mapped.images.count,
            videoCount: mapped.videos.count,
            audioCount: mapped.audios.count,
            hasTool: message.toolCalls != nil || message.toolCallId != nil,
            toolCalls: message.toolCalls.map { calls in
                calls.map {
                    SessionMessageSignature.ToolCallIdentity(
                        name: $0.function.name,
                        argumentsJSON: $0.function.arguments
                    )
                }
            },
            toolResultName: message.name
        )
    }

    func stream(_ request: SessionStreamRequest) async -> AsyncThrowingStream<Generation, Error>? {
        guard let last = request.incoming.last, last.role == "user" else {
            #if DEBUG || ENABLE_TESTING
                lastOutcome = "last-not-user"
            #endif
            return nil
        }
        let signatures = request.incoming.map(Self.signature)

        if var entry = entries[request.key] {
            guard !entry.busy else {
                #if DEBUG || ENABLE_TESTING
                    lastOutcome = "busy"
                #endif
                return nil
            }
            if let start = SessionPrefixPlanner.suffixStart(previous: entry.history, incoming: signatures) {
                #if DEBUG || ENABLE_TESTING
                    lastReuse = true
                    lastOutcome = "reuse"
                #endif
                entry.session.value.generateParameters = request.parameters
                entry.session.value.additionalContext = request.additionalContext
                entry.session.value.tools = request.tools
                entry.busy = true
                entry.lastUsed = Date()
                entry.pendingSuffix = Array(signatures[start...])
                entries[request.key] = entry
                let suffixMessages = mapOpenAIChatToMLX(Array(request.incoming[start...]))
                return entry.session.value.streamDetails(to: suffixMessages)
            }
            #if DEBUG || ENABLE_TESTING
                lastOutcome = "diverged"
            #endif
            entries.removeValue(forKey: request.key)
            await entry.session.value.clear()
        }

        return await startNewSession(request, signatures: signatures)
    }

    private func startNewSession(
        _ request: SessionStreamRequest,
        signatures: [SessionMessageSignature]
    ) async -> AsyncThrowingStream<Generation, Error> {
        #if DEBUG || ENABLE_TESTING
            let didDiverge = lastOutcome == "diverged"
            lastReuse = false
            lastOutcome = didDiverge ? "diverged" : "new"
        #endif
        let historyCount = request.incoming.count - 1
        let session = ChatSession(
            request.container,
            history: mapOpenAIChatToMLX(Array(request.incoming.prefix(historyCount))),
            generateParameters: request.parameters,
            additionalContext: request.additionalContext,
            tools: request.tools
        )
        entries[request.key] = Entry(
            session: UncheckedChatSession(value: session),
            history: signatures,
            pendingSuffix: [],
            lastUsed: Date(),
            busy: true
        )
        await evictIfNeeded(except: request.key)
        let lastMessage = mapOpenAIChatToMLX([request.incoming[historyCount]])
        return session.streamDetails(to: lastMessage)
    }

    func lastRecordedOutcome() -> String {
        lastOutcome
    }

    #if DEBUG || ENABLE_TESTING
        func debugLastReuse() -> Bool {
            lastReuse
        }

        func debugLastOutcome() -> String {
            lastOutcome
        }
    #endif

    func finish(
        key: String,
        assistantText: String,
        toolCalls: [SessionMessageSignature.ToolCallIdentity]
    ) {
        guard var entry = entries[key] else { return }
        entry.busy = false
        entry.lastUsed = Date()
        entry.history.append(contentsOf: entry.pendingSuffix)
        entry.pendingSuffix = []
        if !assistantText.isEmpty || !toolCalls.isEmpty {
            entry.history.append(
                SessionMessageSignature(
                    role: "assistant",
                    content: toolCalls.isEmpty ? assistantText : "",
                    hasTool: !toolCalls.isEmpty,
                    toolCalls: toolCalls.isEmpty ? nil : toolCalls
                )
            )
        }
        entries[key] = entry
    }

    func fail(key: String) async {
        guard let entry = entries.removeValue(forKey: key) else { return }
        await entry.session.value.clear()
    }

    func clearModel(_ modelName: String) async {
        let prefix = "\(modelName)|"
        let keys = entries.keys.filter { $0.hasPrefix(prefix) }
        for key in keys {
            guard let entry = entries.removeValue(forKey: key) else { continue }
            await entry.session.value.clear()
        }
    }

    private func evictIfNeeded(except key: String) async {
        while entries.count > maxEntries {
            let victim = entries
                .filter { $0.key != key }
                .min { $0.value.lastUsed < $1.value.lastUsed }?
                .key
            guard let victim, let entry = entries.removeValue(forKey: victim) else { return }
            await entry.session.value.clear()
        }
    }
}
