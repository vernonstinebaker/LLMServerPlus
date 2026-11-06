import Foundation
import LLMServerModels
@preconcurrency import MLXLMCommon

/// Owns one `ChatSession` per `(model, session id)` so a multi-turn client can
/// reuse the KV prefix the previous turn left in the cache.
///
/// The store serializes turns per session. A concurrent turn or a transcript
/// that does not extend the recorded history falls back to the stateless path.
actor SessionCache {
    private struct Entry {
        let session: ChatSession
        var history: [SessionMessageSignature]
        var pendingSuffix: [SessionMessageSignature]
        var lastUsed: Date
        var busy: Bool
    }

    private var entries: [String: Entry] = [:]
    private let maxEntries: Int
    private(set) var lastReuse = false
    private(set) var lastHistoryCount = 0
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
            content: message.textContent ?? "",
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

    func stream(
        key: String,
        container: ModelContainer,
        incoming: [OpenAIModels.ChatMessage],
        parameters: GenerateParameters,
        additionalContext: [String: any Sendable]?,
        tools: [[String: any Sendable]]?
    ) async -> AsyncThrowingStream<Generation, Error>? {
        guard let last = incoming.last, last.role == "user" else {
            #if DEBUG || ENABLE_TESTING
                lastOutcome = "last-not-user"
            #endif
            return nil
        }
        let signatures = incoming.map(Self.signature)

        if var entry = entries[key] {
            guard !entry.busy else {
                #if DEBUG || ENABLE_TESTING
                    lastOutcome = "busy"
                #endif
                return nil
            }
            if
                let start = SessionPrefixPlanner.suffixStart(
                    previous: entry.history,
                    incoming: signatures
                )
            {
                #if DEBUG || ENABLE_TESTING
                    lastReuse = true
                    lastHistoryCount = entry.history.count
                    lastOutcome = "reuse"
                #endif
                entry.session.generateParameters = parameters
                entry.session.additionalContext = additionalContext
                entry.session.tools = tools
                entry.busy = true
                entry.lastUsed = Date()
                entry.pendingSuffix = Array(signatures[start...])
                entries[key] = entry
                return entry.session.streamDetails(to: mapOpenAIChatToMLX(Array(incoming[start...])))
            }
            #if DEBUG || ENABLE_TESTING
                lastOutcome = "diverged"
            #endif
            entries.removeValue(forKey: key)
            await entry.session.clear()
        }

        #if DEBUG || ENABLE_TESTING
            let didDiverge = lastOutcome == "diverged"
            lastReuse = false
            lastHistoryCount = 0
            lastOutcome = didDiverge ? "diverged" : "new"
        #endif
        let historyCount = incoming.count - 1
        let session = ChatSession(
            container,
            history: mapOpenAIChatToMLX(Array(incoming.prefix(historyCount))),
            generateParameters: parameters,
            additionalContext: additionalContext,
            tools: tools
        )
        entries[key] = Entry(
            session: session,
            history: signatures,
            pendingSuffix: [],
            lastUsed: Date(),
            busy: true
        )
        await evictIfNeeded(except: key)
        let lastMessage = mapOpenAIChatToMLX([incoming[historyCount]])
        return session.streamDetails(to: lastMessage)
    }

    func lastRecordedOutcome() -> String {
        lastOutcome
    }

    #if DEBUG || ENABLE_TESTING
        func debugLastReuse() -> Bool {
            lastReuse
        }

        func debugLastHistoryCount() -> Int {
            lastHistoryCount
        }

        func debugLastOutcome() -> String {
            lastOutcome
        }

        func debugHistory(key: String) -> [SessionMessageSignature] {
            entries[key]?.history ?? []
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
        await entry.session.clear()
    }

    func clearModel(_ modelName: String) async {
        let prefix = "\(modelName)|"
        let keys = entries.keys.filter { $0.hasPrefix(prefix) }
        for key in keys {
            guard let entry = entries.removeValue(forKey: key) else { continue }
            await entry.session.clear()
        }
    }

    private func evictIfNeeded(except key: String) async {
        while entries.count > maxEntries {
            let victim = entries
                .filter { $0.key != key }
                .min { $0.value.lastUsed < $1.value.lastUsed }?
                .key
            guard let victim, let entry = entries.removeValue(forKey: victim) else { return }
            await entry.session.clear()
        }
    }
}
