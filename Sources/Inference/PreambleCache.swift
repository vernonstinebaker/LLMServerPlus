import Foundation
import LLMServerModels
@preconcurrency import MLXLMCommon

struct SendableChatSession: @unchecked Sendable {
    let value: ChatSession
}

struct PreambleAnchorRequest {
    let key: PreambleCacheKey
    let container: ModelContainer
    let instructions: String
    let parameters: GenerateParameters
    let additionalContext: [String: any Sendable]?
    let tools: [[String: any Sendable]]?
}

struct PreambleForkRequest {
    let key: PreambleCacheKey
    let history: [MLXLMCommon.Chat.Message]
    let parameters: GenerateParameters
    let additionalContext: [String: any Sendable]?
    let tools: [[String: any Sendable]]?
    let components: GenerationComponents

    init(
        key: PreambleCacheKey,
        history: [MLXLMCommon.Chat.Message],
        parameters: GenerateParameters,
        additionalContext: [String: any Sendable]?,
        tools: [[String: any Sendable]]?,
        components: GenerationComponents = .init()
    ) {
        self.key = key
        self.history = history
        self.parameters = parameters
        self.additionalContext = additionalContext
        self.tools = tools
        self.components = components
    }
}

actor PreambleCache {
    private struct AnchorEntry {
        let session: SendableChatSession?
        let clearHandler: @Sendable () async -> Void
        var lastUsed: Date
    }

    private var anchors: [PreambleCacheKey: AnchorEntry] = [:]
    private let maxEntries: Int
    private var hitCount = 0
    private var missCount = 0

    init(maxEntries: Int) {
        self.maxEntries = max(1, maxEntries)
    }

    func forkSession(_ request: PreambleForkRequest) async -> SendableChatSession? {
        guard var entry = anchors[request.key], let anchor = entry.session?.value else {
            missCount += 1
            return nil
        }
        hitCount += 1
        entry.lastUsed = Date()
        anchors[request.key] = entry
        let forked = await anchor.fork(history: request.history)
        forked.generateParameters = request.parameters
        forked.additionalContext = request.additionalContext
        forked.tools = request.tools
        forked.components = request.components
        return SendableChatSession(value: forked)
    }

    func record(
        from completedSession: SendableChatSession,
        request: PreambleAnchorRequest
    ) async {
        if var existing = anchors[request.key] {
            existing.lastUsed = Date()
            anchors[request.key] = existing
            return
        }
        guard let snapshot = await completedSession.value.preambleCache() else { return }
        let anchor = ChatSession(
            request.container,
            instructions: request.instructions,
            generateParameters: request.parameters,
            additionalContext: request.additionalContext,
            tools: request.tools
        )
        do {
            try await anchor.attachCache(snapshot)
        } catch {
            await anchor.clear()
            return
        }
        let boxed = SendableChatSession(value: anchor)
        await insert(
            AnchorEntry(
                session: boxed,
                clearHandler: { await boxed.value.clear() },
                lastUsed: Date()
            ),
            for: request.key
        )
    }

    func clearModel(_ modelName: String) async {
        let keys = anchors.keys.filter { $0.modelName == modelName }
        for key in keys {
            guard let entry = anchors.removeValue(forKey: key) else { continue }
            await entry.clearHandler()
        }
    }

    func clearAll(except excludedModelName: String? = nil) async {
        let keys = anchors.keys.filter { $0.modelName != excludedModelName }
        for key in keys {
            guard let entry = anchors.removeValue(forKey: key) else { continue }
            await entry.clearHandler()
        }
    }

    private func insert(_ entry: AnchorEntry, for key: PreambleCacheKey) async {
        anchors[key] = entry
        await evictIfNeeded(except: key)
    }

    private func evictIfNeeded(except key: PreambleCacheKey) async {
        while anchors.count > maxEntries {
            let victim = anchors
                .filter { $0.key != key }
                .min { $0.value.lastUsed < $1.value.lastUsed }?
                .key
            guard let victim, let entry = anchors.removeValue(forKey: victim) else { return }
            await entry.clearHandler()
        }
    }

    #if DEBUG || ENABLE_TESTING
        func debugEntryCount() -> Int {
            anchors.count
        }

        func debugContains(key: PreambleCacheKey) -> Bool {
            anchors[key] != nil
        }

        func debugHitCount() -> Int {
            hitCount
        }

        func debugMissCount() -> Int {
            missCount
        }

        func _testInsertAnchor(key: PreambleCacheKey, onClear: @escaping @Sendable () async -> Void) async {
            await insert(AnchorEntry(session: nil, clearHandler: onClear, lastUsed: Date()), for: key)
        }

        func _testTouch(key: PreambleCacheKey) {
            guard var entry = anchors[key] else {
                missCount += 1
                return
            }
            hitCount += 1
            entry.lastUsed = Date()
            anchors[key] = entry
        }
    #endif
}
