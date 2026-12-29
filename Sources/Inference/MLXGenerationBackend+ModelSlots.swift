import Foundation
import LLMServerModels
import MLX
import MLXHuggingFace
@preconcurrency import MLXLMCommon
import MLXVLM
import Tokenizers

extension MLXGenerationBackend {
    public func unloadModel(name: String) async {
        await evictSlots(named: [name], clearSessions: true, settleDelay: true)
    }

    public func unloadAllModels(except name: String? = nil) async -> [String] {
        let targets = modelSlots.keys.filter { $0 != name }.sorted()
        await evictSlots(named: targets, clearSessions: true, settleDelay: true)
        await preambleCache.clearAll(except: name)
        return targets
    }

    public func preloadModel(at path: String, name: String) async throws {
        try await MLXInferenceStream.withDefaultStream { @Sendable in
            _ = try await self.loadContainer(modelPath: path, name: name)
        }
    }

    func getOrCreateBatchEngine(for modelName: String, container: ModelContainer) async -> BatchEngine {
        if let existing = modelSlots[modelName]?.readySlot?.batchEngine {
            let isShutdown = await existing.isShutdown
            if !isShutdown { return existing }
        }
        let engine = await container.makeBatchEngine(maxBatchSize: maxConcurrentInferenceSlots)
        if case var .ready(slot) = modelSlots[modelName] {
            slot.batchEngine = engine
            modelSlots[modelName] = .ready(slot)
        }
        return engine
    }

    func loadMTPDrafter(modelPath: String, name: String, targetPath: String) async throws -> MTPDrafterContainer {
        if let existing = modelSlots[name]?.readySlot?.mtpDrafter {
            return existing
        }
        let drafterURL = URL(fileURLWithPath: modelPath)
        let targetIsVision = isVisionModel(at: URL(fileURLWithPath: targetPath))
        let container: MTPDrafterContainer = if targetIsVision {
            try await MTPDrafterModelFactory.visionLanguage.loadContainer(
                from: drafterURL,
                using: #huggingFaceTokenizerLoader()
            )
        } else {
            try await MTPDrafterModelFactory.shared.loadContainer(
                from: drafterURL,
                using: #huggingFaceTokenizerLoader()
            )
        }
        if case var .ready(slot) = modelSlots[name] {
            slot.mtpDrafter = container
            modelSlots[name] = .ready(slot)
        }
        return container
    }

    func loadContainer(modelPath: String, name: String) async throws -> ModelEntry {
        await prepareForModelSwitch(to: name)

        switch modelSlots[name] {
        case var .ready(slot):
            slot.lastUsedAt = Date()
            modelSlots[name] = .ready(slot)
            scheduleIdleEviction(for: name)
            return slot.entry
        case let .loading(task):
            return try await task.value
        case nil:
            break
        }

        try await enforceResidencyBudget(candidatePath: modelPath)

        let policy = prefixCachePolicy
        let task = Task<ModelEntry, Error> {
            try await MLXInferenceStream.withDefaultStream { @Sendable in
                try await Self.loadModelEntry(
                    from: URL(fileURLWithPath: modelPath),
                    modelName: name,
                    policy: policy
                )
            }
        }
        modelSlots[name] = .loading(task)

        do {
            let entry = try await task.value
            modelSlots[name] = .ready(ResidentModelSlot(entry: entry, lastUsedAt: Date()))
            cachedConfig = nil
            scheduleIdleEviction(for: name)
            if let systemMax = GPU.maxRecommendedWorkingSetBytes() {
                Memory.cacheLimit = cacheLimitForLoad(weightsSizeBytes: entry.weightsSizeBytes, systemMax: systemMax)
            }
            purgeGPU()
            return entry
        } catch {
            if case .loading = modelSlots[name] {
                modelSlots.removeValue(forKey: name)
            }
            throw error
        }
    }

    private func prepareForModelSwitch(to name: String) async {
        let readyOthers = modelSlots.compactMap { key, value -> (String, Date)? in
            guard key != name, case let .ready(slot) = value else { return nil }
            return (key, slot.lastUsedAt)
        }
        let overflow = readyOthers.count - (maxCachedModels - 1)
        guard overflow > 0 else { return }
        let victims = readyOthers.sorted { $0.1 < $1.1 }.prefix(overflow).map(\.0)
        await evictSlots(named: victims, clearSessions: true, settleDelay: true)
    }

    /// Refuses a load that would push total resident weights past the budget,
    /// evicting LRU models first. Runs before any weight I/O for the candidate.
    private func enforceResidencyBudget(candidatePath: String) async throws {
        guard let budget = residencyBudget else { return }
        let candidateBytes = computeWeightsSizeBytes(at: URL(fileURLWithPath: candidatePath))
        switch budget.admit(candidateBytes: candidateBytes, residentBytes: totalWeightsBytes()) {
        case .fits:
            return
        case let .fitsAfterEvicting(needed):
            var remaining = needed
            let victims = modelSlots.compactMap { key, state -> (String, ResidentModelSlot)? in
                guard case let .ready(slot) = state else { return nil }
                return (key, slot)
            }.sorted { $0.1.lastUsedAt < $1.1.lastUsedAt }
            for (victim, slot) in victims where remaining > 0 {
                remaining -= slot.entry.weightsSizeBytes
                await evictSlots(named: [victim], clearSessions: true, settleDelay: false)
            }
            if candidateBytes + totalWeightsBytes() > budget.limitBytes {
                throw SchedulerError.exceedsResidencyBudget(
                    modelBytes: candidateBytes,
                    budgetBytes: budget.limitBytes
                )
            }
        case .exceeds:
            throw SchedulerError.exceedsResidencyBudget(
                modelBytes: candidateBytes,
                budgetBytes: budget.limitBytes
            )
        }
    }

    private func evictSlots(named names: [String], clearSessions: Bool, settleDelay: Bool) async {
        guard !names.isEmpty else { return }
        var enginesToShutdown: [BatchEngine] = []
        for modelName in names {
            await preambleCache.clearModel(modelName)
            if clearSessions {
                await sessionCache.clearModel(modelName)
            }
            guard let state = modelSlots.removeValue(forKey: modelName) else { continue }
            switch state {
            case let .loading(task):
                task.cancel()
            case let .ready(slot):
                slot.idleEvictionTask?.cancel()
                clearCacheCoordinator(for: modelName, container: slot.entry.container)
                if let engine = slot.batchEngine {
                    enginesToShutdown.append(engine)
                }
            }
        }
        for engine in enginesToShutdown {
            await engine.shutdown()
        }
        if settleDelay, !enginesToShutdown.isEmpty {
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        cachedConfig = nil
        purgeGPU()
    }

    func markGenerationStarted(for name: String) {
        guard case var .ready(slot) = modelSlots[name] else { return }
        slot.activeGenerations += 1
        slot.idleEvictionTask?.cancel()
        slot.idleEvictionTask = nil
        modelSlots[name] = .ready(slot)
    }

    func markGenerationFinished(for name: String) {
        guard case var .ready(slot) = modelSlots[name] else { return }
        slot.activeGenerations = max(0, slot.activeGenerations - 1)
        if slot.activeGenerations == 0 {
            slot.lastUsedAt = Date()
        }
        modelSlots[name] = .ready(slot)
        if slot.activeGenerations == 0 {
            scheduleIdleEviction(for: name)
        }
    }

    private func scheduleIdleEviction(for name: String) {
        guard case var .ready(slot) = modelSlots[name] else { return }
        slot.idleEvictionTask?.cancel()
        slot.idleEvictionTask = nil
        guard idleTimeoutSeconds > 0 else {
            modelSlots[name] = .ready(slot)
            return
        }
        let timeout = idleTimeoutSeconds
        slot.idleEvictionTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout) * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            await evictIfIdle(name: name, timeoutSeconds: timeout)
        }
        modelSlots[name] = .ready(slot)
    }

    private func evictIfIdle(name: String, timeoutSeconds: Int) async {
        guard case let .ready(slot) = modelSlots[name], slot.activeGenerations == 0 else { return }
        let elapsed = Date().timeIntervalSince(slot.lastUsedAt)
        guard elapsed >= Double(timeoutSeconds) else { return }
        await evictSlots(named: [name], clearSessions: false, settleDelay: true)
    }

    private func clearCacheCoordinator(for name: String, container: ModelContainer) {
        prefixCacheTracker.clear(modelName: name)
        guard let coordinator = container.cacheCoordinator else { return }
        coordinator.clear()
        cacheInvalidationCount += 1
    }

    private func purgeGPU() {
        MLXInferenceStream.withDefaultStream {
            MLXInferenceStream.withLock {
                MLXInferenceStream.gpu.synchronize()
                Memory.clearCache()
                MLXInferenceStream.gpu.synchronize()
            }
        }
    }

    private static func loadModelEntry(
        from modelURL: URL,
        modelName: String,
        policy: PrefixCachePolicy
    ) async throws -> ModelEntry {
        let isVLM = isVisionModel(at: modelURL)
        let container = try await loadContainerForURL(modelURL, isVLM: isVLM)
        if container.cacheCoordinator == nil {
            try container.enableCaching(config: policy.makeCacheCoordinatorConfig(modelKey: modelName))
        }
        return ModelEntry(container: container, weightsSizeBytes: computeWeightsSizeBytes(at: modelURL))
    }

    static func loadContainerForURL(_ url: URL, isVLM: Bool) async throws -> ModelContainer {
        await FlintModelRegistration.register()
        if isVLM {
            return try await VLMModelFactory.shared.loadContainer(from: url, using: #huggingFaceTokenizerLoader())
        }
        return try await loadModelContainer(from: url, using: #huggingFaceTokenizerLoader())
    }
}
