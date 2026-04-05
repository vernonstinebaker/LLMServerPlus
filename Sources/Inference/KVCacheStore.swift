import Foundation
import LLMServerModels
import MLX
@preconcurrency import MLXLMCommon
import os.log

public actor CacheDiskCoordinator {
    public init() {}

    public func save(url: URL, cache: [any KVCache], metadata: [String: String]) throws {
        let tempURL = url.deletingPathExtension().appendingPathExtension("tmp")
        if FileManager.default.fileExists(atPath: tempURL.path) {
            try? FileManager.default.removeItem(at: tempURL)
        }
        try savePromptCache(url: tempURL, cache: cache, metadata: metadata)

        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
        try FileManager.default.moveItem(at: tempURL, to: url)
    }
}

public struct KVCacheStore {
    public final class Entry {
        var cache: [any KVCache]?
        var tokens: [Int]?
        var ssdPath: URL?
        var modelName: String
        var lastAccess: Date
        var sizeBytes: Int
        var contentHash: String?

        init(
            cache: [any KVCache]?,
            tokens: [Int]? = nil,
            ssdPath: URL? = nil,
            modelName: String,
            sizeBytes: Int,
            contentHash: String? = nil
        ) {
            self.cache = cache
            self.tokens = tokens
            self.ssdPath = ssdPath
            self.modelName = modelName
            lastAccess = Date()
            self.sizeBytes = sizeBytes
            self.contentHash = contentHash
        }
    }

    private var entries: [String: Entry] = [:]
    private var lruOrder: [String] = []
    public private(set) var totalHotBytes = 0

    private let ssdCacheDir: URL
    private let maxSSDBytes: Int
    private let diskCoordinator: CacheDiskCoordinator
    private let maxPrefixCachesPerModel: Int

    #if DEBUG
        public var lastSaveTask: Task<Void, Never>?
    #else
        var lastSaveTask: Task<Void, Never>?
    #endif

    public init(
        ssdCacheDir: URL? = nil,
        maxSSDBytes: Int = 4 * 1024 * 1024 * 1024,
        diskCoordinator: CacheDiskCoordinator = CacheDiskCoordinator(),
        maxPrefixCachesPerModel: Int = 2
    ) {
        let cacheRoot = ssdCacheDir ?? Self.defaultCacheDirectory()
        try? FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        self.ssdCacheDir = cacheRoot
        self.maxSSDBytes = maxSSDBytes
        self.diskCoordinator = diskCoordinator
        self.maxPrefixCachesPerModel = maxPrefixCachesPerModel
    }

    public static func computeBudget(modelWeightsBytes: Int64) -> Int {
        let systemRAM = Int(ProcessInfo.processInfo.physicalMemory)
        let available = systemRAM - Int(modelWeightsBytes)
        let budget = available / 2
        return max(512 * 1024 * 1024, budget)
    }

    public mutating func getCache(sessionId: String, modelName: String) -> ([any KVCache]?, [Int]?) {
        guard let entry = entries[sessionId] else {
            return (nil, nil)
        }

        if entry.modelName != modelName {
            evictEntry(sessionId: sessionId, saveSSD: false)
            return (nil, nil)
        }

        if let cache = entry.cache {
            touchLRU(sessionId)
            return (Self.deepCopyCache(cache), entry.tokens)
        }

        guard let ssdPath = entry.ssdPath else {
            return (nil, nil)
        }

        do {
            let (cache, metadata) = try loadPromptCache(url: ssdPath)
            guard Self.isValidCache(cache) else {
                evictEntry(sessionId: sessionId, saveSSD: false)
                return (nil, nil)
            }

            entry.cache = cache
            if let tokensString = metadata["tokens"], let data = tokensString.data(using: .utf8) {
                entry.tokens = try? JSONCoding.decode([Int].self, from: data)
            }

            let bytes = Self.cacheBytes(cache)
            entry.sizeBytes = bytes
            totalHotBytes += bytes
            entry.lastAccess = Date()
            touchLRU(sessionId)
            return (Self.deepCopyCache(cache), entry.tokens)
        } catch {
            evictEntry(sessionId: sessionId, saveSSD: false)
            return (nil, nil)
        }
    }

    public mutating func putCache(sessionId: String, cache: [any KVCache], tokens: [Int]?, modelName: String) {
        let bytes = Self.cacheBytes(cache)

        if let existing = entries[sessionId] {
            totalHotBytes -= existing.sizeBytes
            existing.cache = cache
            existing.tokens = tokens
            existing.sizeBytes = bytes
            existing.lastAccess = Date()
            existing.modelName = modelName
            existing.ssdPath = nil
        } else {
            entries[sessionId] = Entry(cache: cache, tokens: tokens, modelName: modelName, sizeBytes: bytes)
        }

        totalHotBytes += bytes
        touchLRU(sessionId)
    }

    public mutating func ensureBudget(_ budgetBytes: Int) {
        while totalHotBytes > budgetBytes, let coldest = lruOrder.last {
            evictToSSD(sessionId: coldest)
        }
    }

    public mutating func evictToSSD(sessionId: String) {
        guard let entry = entries[sessionId], let cache = entry.cache else {
            lruOrder.removeAll { $0 == sessionId }
            return
        }

        if entry.ssdPath == nil {
            saveToDisk(sessionId: sessionId, cache: cache, tokens: entry.tokens, modelName: entry.modelName)
        }

        totalHotBytes -= entry.sizeBytes
        entry.cache = nil
        entry.sizeBytes = 0
        lruOrder.removeAll { $0 == sessionId }
    }

    public mutating func saveToDisk(sessionId: String, cache: [any KVCache], tokens: [Int]?, modelName: String) {
        let url = ssdCacheDir.appendingPathComponent("\(sessionId).safetensors")
        let box = CacheBox(cache)
        entries[sessionId]?.ssdPath = url
        let coordinator = diskCoordinator

        let task = Task.detached(priority: .background) {
            do {
                var metadata = ["model": modelName]
                if let tokens {
                    let data = try JSONCoding.encode(tokens)
                    if let string = String(data: data, encoding: .utf8) {
                        metadata["tokens"] = string
                    }
                }
                try await coordinator.save(url: url, cache: box.cache, metadata: metadata)
            } catch {
                os_log(.error, "KVCacheStore: failed to save cache to disk: %{public}@", error.localizedDescription)
            }
        }

        lastSaveTask = task
        pruneSSDIfNeeded()
    }

    public mutating func invalidate(sessionId: String) {
        evictEntry(sessionId: sessionId, saveSSD: false)
    }

    public mutating func invalidateModel(_ modelName: String) {
        let sessions = entries.filter { $0.value.modelName == modelName }.map(\.key)
        for sessionId in sessions {
            evictEntry(sessionId: sessionId, saveSSD: false)
        }
    }

    public mutating func clearAll() {
        for sessionId in Array(entries.keys) {
            evictEntry(sessionId: sessionId, saveSSD: false)
        }
    }

    public mutating func pruneSSDIfNeeded() {
        let fileManager = FileManager.default
        guard
            let items = try? fileManager.contentsOfDirectory(
                at: ssdCacheDir,
                includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
            ) else
        {
            return
        }

        var files = items.compactMap { url -> (URL, Int, Date)? in
            guard url.pathExtension == "safetensors" else { return nil }
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return (url, values?.fileSize ?? 0, values?.contentModificationDate ?? .distantPast)
        }

        let totalSize = files.reduce(0) { $0 + $1.1 }
        guard totalSize > maxSSDBytes else {
            return
        }

        files.sort { $0.2 < $1.2 }
        var freed = 0
        var deletedURLs = Set<URL>()
        let target = totalSize - maxSSDBytes

        for (url, size, _) in files where freed < target {
            try? fileManager.removeItem(at: url)
            deletedURLs.insert(url)
            freed += size
        }

        for entry in entries.values where entry.ssdPath != nil {
            if let ssdPath = entry.ssdPath, deletedURLs.contains(ssdPath) {
                entry.ssdPath = nil
            }
        }
    }

    public static func prefixKey(modelName: String, hash: String) -> String {
        "prefix_\(modelName)_\(hash)"
    }

    public mutating func getPrefixCache(modelName: String, hash: String) -> ([any KVCache]?, [Int]?) {
        let key = Self.prefixKey(modelName: modelName, hash: hash)
        guard let entry = entries[key], entry.modelName == modelName else {
            return (nil, nil)
        }

        if let cache = entry.cache {
            touchLRU(key)
            return (Self.deepCopyCache(cache), entry.tokens)
        }

        guard let ssdPath = entry.ssdPath, FileManager.default.fileExists(atPath: ssdPath.path) else {
            return (nil, nil)
        }

        do {
            let (cache, metadata) = try loadPromptCache(url: ssdPath)
            guard Self.isValidCache(cache) else {
                evictEntry(sessionId: key, saveSSD: false)
                return (nil, nil)
            }

            entry.cache = cache
            if
                entry.tokens == nil,
                let tokensString = metadata["tokens"],
                let data = tokensString.data(using: .utf8)
            {
                entry.tokens = try? JSONCoding.decode([Int].self, from: data)
            }

            let bytes = Self.cacheBytes(cache)
            entry.sizeBytes = bytes
            totalHotBytes += bytes
            entry.lastAccess = Date()
            touchLRU(key)
            return (Self.deepCopyCache(cache), entry.tokens)
        } catch {
            evictEntry(sessionId: key, saveSSD: false)
            return (nil, nil)
        }
    }

    public mutating func putPrefixCache(_ cache: [any KVCache], tokens: [Int]?, modelName: String, hash: String) {
        let key = Self.prefixKey(modelName: modelName, hash: hash)
        let snapshot = Self.deepCopyCache(cache)
        putCache(sessionId: key, cache: snapshot, tokens: tokens, modelName: modelName)
        entries[key]?.contentHash = hash
        saveToDisk(sessionId: key, cache: snapshot, tokens: tokens, modelName: modelName)
        prunePrefixCaches(modelName: modelName, keepKey: key)
    }

    public func hasPrefixCache(modelName: String, hash: String) -> Bool {
        let key = Self.prefixKey(modelName: modelName, hash: hash)
        return entries[key] != nil
    }

    public mutating func invalidatePrefixCache(modelName: String, hash: String) {
        let key = Self.prefixKey(modelName: modelName, hash: hash)
        evictEntry(sessionId: key, saveSSD: false)
    }

    public static func cacheBytes(_ cache: [any KVCache]) -> Int {
        cache.flatMap(\.state).reduce(0) { $0 + $1.nbytes }
    }

    public static func deepCopyCache(_ source: [any KVCache]) -> [any KVCache] {
        source.map { layer in
            switch layer {
            case let src as ChunkedKVCache:
                let dst = ChunkedKVCache()
                dst.state = src.state
                dst.metaState = src.metaState
                return dst

            case let src as KVCacheSimple:
                let dst = KVCacheSimple()
                let state = src.state
                if !state.isEmpty {
                    dst.state = state
                }
                return dst

            case let src as RotatingKVCache:
                let meta = src.metaState
                let maxSize = meta.count >= 2 ? (Int(meta[1]) ?? 4096) : 4096
                let dst = RotatingKVCache(maxSize: maxSize)
                let state = src.state
                if !state.isEmpty {
                    dst.state = state
                }
                dst.metaState = meta
                return dst

            case let src as QuantizedKVCache:
                let dst = QuantizedKVCache()
                dst.state = src.state
                dst.metaState = src.metaState
                return dst

            case let src as MambaCache:
                let dst = MambaCache()
                dst.state = src.state
                return dst

            case let src as ArraysCache:
                let state = src.state
                let dst = ArraysCache(size: state.count)
                dst.state = state
                return dst

            default:
                let dst = KVCacheSimple()
                dst.state = layer.state
                return dst
            }
        }
    }

    #if DEBUG
        public static func _testIsValidCache(_ cache: [any KVCache]) -> Bool {
            isValidCache(cache)
        }

        public mutating func _testPutSized(sessionId: String, modelName: String, sizeBytes: Int) {
            if let existing = entries[sessionId] {
                totalHotBytes -= existing.sizeBytes
                existing.sizeBytes = sizeBytes
                existing.cache = [KVCacheSimple()]
                existing.modelName = modelName
                existing.lastAccess = Date()
                existing.ssdPath = nil
            } else {
                entries[sessionId] = Entry(cache: [KVCacheSimple()], modelName: modelName, sizeBytes: sizeBytes)
            }
            totalHotBytes += sizeBytes
            touchLRU(sessionId)
        }

        public func _testHasSession(id: String) -> Bool {
            entries[id] != nil
        }
    #endif

    private static func defaultCacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("llmserverplus", isDirectory: true)
            .appendingPathComponent("kv", isDirectory: true)
    }

    private mutating func prunePrefixCaches(modelName: String, keepKey: String) {
        let prefix = "prefix_\(modelName)_"
        let prefixEntries = entries
            .filter { $0.key.hasPrefix(prefix) && $0.key != keepKey }
            .sorted { $0.value.lastAccess < $1.value.lastAccess }
        let excess = (prefixEntries.count + 1) - maxPrefixCachesPerModel
        guard excess > 0 else {
            return
        }

        for entry in prefixEntries.prefix(excess) {
            evictEntry(sessionId: entry.key, saveSSD: false)
        }
    }

    private mutating func touchLRU(_ sessionId: String) {
        lruOrder.removeAll { $0 == sessionId }
        lruOrder.insert(sessionId, at: 0)
    }

    private mutating func evictEntry(sessionId: String, saveSSD: Bool) {
        guard let entry = entries[sessionId] else {
            return
        }

        if saveSSD, let cache = entry.cache, entry.ssdPath == nil {
            saveToDisk(sessionId: sessionId, cache: cache, tokens: entry.tokens, modelName: entry.modelName)
        }

        if entry.cache != nil {
            totalHotBytes -= entry.sizeBytes
        }

        if let path = entry.ssdPath {
            try? FileManager.default.removeItem(at: path)
        }

        entries.removeValue(forKey: sessionId)
        lruOrder.removeAll { $0 == sessionId }
    }

    private static func isValidCache(_ cache: [any KVCache]) -> Bool {
        guard !cache.isEmpty, cache.allSatisfy({ !$0.state.isEmpty }) else {
            return false
        }

        return cache.contains(where: { !($0 is ArraysCache) && $0.offset > 0 })
    }
}
