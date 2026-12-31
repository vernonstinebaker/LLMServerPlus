import Foundation
import LLMServerModels
@preconcurrency import MLXLMCommon

struct SendableChatSession: @unchecked Sendable {
    let value: ChatSession
}

struct SendablePromptCacheSnapshot: @unchecked Sendable {
    let value: PromptCacheSnapshot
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
    let anchor: PreambleAnchorRequest
    let history: [MLXLMCommon.Chat.Message]
    let components: GenerationComponents
    let speculativeDecoding: SpeculativeDecodingConfig?

    init(
        anchor: PreambleAnchorRequest,
        history: [MLXLMCommon.Chat.Message],
        components: GenerationComponents = .init(),
        speculativeDecoding: SpeculativeDecodingConfig? = nil
    ) {
        self.anchor = anchor
        self.history = history
        self.components = components
        self.speculativeDecoding = speculativeDecoding
    }
}

actor PreambleCache {
    private struct AnchorEntry {
        let snapshot: SendablePromptCacheSnapshot?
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
        guard var entry = anchors[request.anchor.key], let snapshot = entry.snapshot?.value else {
            missCount += 1
            return nil
        }
        hitCount += 1
        entry.lastUsed = Date()
        anchors[request.anchor.key] = entry
        let copiedSnapshot = PromptCacheSnapshot(
            cache: snapshot.cache.map { $0.copy() },
            metadata: snapshot.metadata,
            state: snapshot.state,
            tokens: snapshot.tokens
        )
        let session = ChatSession(
            request.anchor.container,
            instructions: request.anchor.instructions,
            history: request.history,
            speculativeDecoding: request.speculativeDecoding,
            generateParameters: request.anchor.parameters,
            components: request.components,
            additionalContext: request.anchor.additionalContext,
            tools: request.anchor.tools
        )
        do {
            try await session.attachCache(copiedSnapshot)
        } catch {
            await session.clear()
            return nil
        }
        return SendableChatSession(value: session)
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
        let boxed = SendablePromptCacheSnapshot(value: snapshot)
        await insert(AnchorEntry(snapshot: boxed, clearHandler: {}, lastUsed: Date()), for: request.key)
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
            await insert(AnchorEntry(snapshot: nil, clearHandler: onClear, lastUsed: Date()), for: key)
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
