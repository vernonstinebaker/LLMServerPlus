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
    let preambleKey: PreambleCacheKey?
    let components: GenerationComponents

    init(
        key: String,
        container: ModelContainer,
        incoming: [OpenAIModels.ChatMessage],
        parameters: GenerateParameters,
        additionalContext: [String: any Sendable]?,
        tools: [[String: any Sendable]]?,
        preambleKey: PreambleCacheKey? = nil,
        components: GenerationComponents = .init()
    ) {
        self.key = key
        self.container = container
        self.incoming = incoming
        self.parameters = parameters
        self.additionalContext = additionalContext
        self.tools = tools
        self.preambleKey = preambleKey
        self.components = components
    }
}

/// Owns one `ChatSession` per `(model, session id)` so a multi-turn client can
/// reuse the KV prefix the previous turn left in the cache.
actor SessionCache {
    private struct Entry {
        let session: SendableChatSession
        var history: [SessionMessageSignature]
        var pendingSuffix: [SessionMessageSignature]
        var lastUsed: Date
        var busy: Bool
        var preambleRequest: PreambleAnchorRequest?
    }

    private var entries: [String: Entry] = [:]
    private let maxEntries: Int
    private let preambleCache: PreambleCache?
    private(set) var lastReuse = false
    private(set) var lastOutcome = "none"

    init(maxEntries: Int, preambleCache: PreambleCache? = nil) {
        self.maxEntries = max(1, maxEntries)
        self.preambleCache = preambleCache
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
                        name: $0.function.name, argumentsJSON: $0.function.arguments
                    )
                }
            },
            toolResultName: message.name
        )
    }

    func stream(_ request: SessionStreamRequest) async -> AsyncThrowingStream<Generation, Error>? {
        guard let last = request.incoming.last, last.role == "user" || last.role == "tool" else {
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
                entry.session.value.components = request.components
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
        let split = PreambleCacheKey.splitLeadingSystem(request.incoming)
        let remaining = split.remaining
        let historyMessages = mapOpenAIChatToMLX(Array(remaining.dropLast()))
        let lastMessage = mapOpenAIChatToMLX([remaining[remaining.count - 1]])
        let preambleRequest: PreambleAnchorRequest? = if
            let preambleKey = request.preambleKey, let instructions = split.instructions
        {
            PreambleAnchorRequest(
                key: preambleKey,
                container: request.container,
                instructions: instructions,
                parameters: request.parameters,
                additionalContext: request.additionalContext,
                tools: request.tools
            )
        } else {
            nil
        }
        let forkedSession: SendableChatSession? = if let preambleRequest {
            await preambleCache?.forkSession(
                PreambleForkRequest(
                    key: preambleRequest.key,
                    history: historyMessages,
                    parameters: request.parameters,
                    additionalContext: request.additionalContext,
                    tools: request.tools,
                    components: request.components
                )
            )
        } else {
            nil
        }
        #if DEBUG || ENABLE_TESTING
            let didDiverge = lastOutcome == "diverged"
            lastReuse = false
            lastOutcome = didDiverge ? "diverged" : (forkedSession != nil ? "preamble-reuse" : "new")
        #endif
        let session = forkedSession?.value ?? ChatSession(
            request.container,
            instructions: split.instructions,
            history: historyMessages,
            generateParameters: request.parameters,
            components: request.components,
            additionalContext: request.additionalContext,
            tools: request.tools
        )
        entries[request.key] = Entry(
            session: SendableChatSession(value: session),
            history: signatures,
            pendingSuffix: [],
            lastUsed: Date(),
            busy: true,
            preambleRequest: preambleRequest
        )
        await evictIfNeeded(except: request.key)
        return session.streamDetails(to: lastMessage)
    }

    func lastRecordedOutcome() -> String {
        lastOutcome
    }

    #if DEBUG || ENABLE_TESTING
        func debugLastReuse() -> Bool { lastReuse }
        func debugLastOutcome() -> String { lastOutcome }
    #endif

    func finish(
        key: String,
        assistantText: String,
        toolCalls: [SessionMessageSignature.ToolCallIdentity]
    ) async {
        guard let initial = entries[key] else { return }
        if let preambleRequest = initial.preambleRequest {
            await preambleCache?.record(from: initial.session, request: preambleRequest)
        }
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
        for key in entries.keys.filter({ $0.hasPrefix(prefix) }) {
            guard let entry = entries.removeValue(forKey: key) else { continue }
            await entry.session.value.clear()
        }
        await preambleCache?.clearModel(modelName)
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
