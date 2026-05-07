import Foundation
import Inference
import MLX
import MLXLMCommon
import Testing

struct KVCacheStoreTests {
    private var hasMLXRuntime: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1"
    }

    private func tempCacheDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    private func makeCache() -> [any KVCache] {
        [KVCacheSimple()]
    }

    @Test("model change invalidates session cache")
    func invalidatesOnModelChange() {
        var store = KVCacheStore(ssdCacheDir: tempCacheDirectory())
        store.putCache(sessionId: "s1", cache: makeCache(), tokens: nil, modelName: "a")
        let result = store.getCache(sessionId: "s1", modelName: "b")
        #expect(result.0 == nil)
    }

    @Test("prefix caches are tracked and invalidated")
    func prefixCacheLifecycle() {
        var store = KVCacheStore(ssdCacheDir: tempCacheDirectory())
        store.putPrefixCache(makeCache(), tokens: [1, 2, 3], modelName: "m", hash: "h1")

        #expect(store.hasPrefixCache(modelName: "m", hash: "h1"))

        store.invalidatePrefixCache(modelName: "m", hash: "h1")
        #expect(!store.hasPrefixCache(modelName: "m", hash: "h1"))
    }

    @Test("clear all resets hot bytes")
    func clearAllResetsState() {
        var store = KVCacheStore(ssdCacheDir: tempCacheDirectory())
        store._testPutSized(sessionId: "s1", modelName: "m", sizeBytes: 1024)
        store._testPutSized(sessionId: "s2", modelName: "m", sizeBytes: 2048)

        store.clearAll()

        #expect(store.totalHotBytes == 0)
        #expect(store.getCache(sessionId: "s1", modelName: "m").0 == nil)
        #expect(store.getCache(sessionId: "s2", modelName: "m").0 == nil)
    }

    @Test("get cache returns isolated copy")
    func getCacheReturnsIsolatedCopy() {
        guard hasMLXRuntime else { return }

        var store = KVCacheStore(ssdCacheDir: tempCacheDirectory())
        let src = KVCacheSimple()
        src.state = [MLX.zeros([1, 1, 4, 1]), MLX.zeros([1, 1, 4, 1])]
        store.putCache(sessionId: "s1", cache: [src], tokens: [1], modelName: "m")

        let first = store.getCache(sessionId: "s1", modelName: "m").0
        let second = store.getCache(sessionId: "s1", modelName: "m").0

        let firstSimple = first?.first as? KVCacheSimple
        let secondSimple = second?.first as? KVCacheSimple
        #expect(firstSimple != nil)
        #expect(secondSimple != nil)
        #expect(firstSimple !== secondSimple)
    }

    @Test("prefix cache limit defaults to 2 when not specified")
    func prefixCacheLimitDefault() {
        var store = KVCacheStore(ssdCacheDir: tempCacheDirectory())
        store.putPrefixCache(makeCache(), tokens: [1], modelName: "m", hash: "h1")
        store.putPrefixCache(makeCache(), tokens: [2], modelName: "m", hash: "h2")
        store.putPrefixCache(makeCache(), tokens: [3], modelName: "m", hash: "h3")
        #expect(!store.hasPrefixCache(modelName: "m", hash: "h1"))
        #expect(store.hasPrefixCache(modelName: "m", hash: "h2"))
        #expect(store.hasPrefixCache(modelName: "m", hash: "h3"))
    }

    @Test("configurable prefix cache limit is respected")
    func prefixCacheLimitConfigurable() {
        var store = KVCacheStore(ssdCacheDir: tempCacheDirectory(), maxPrefixCachesPerModel: 4)
        store.putPrefixCache(makeCache(), tokens: [1], modelName: "m", hash: "h1")
        store.putPrefixCache(makeCache(), tokens: [2], modelName: "m", hash: "h2")
        store.putPrefixCache(makeCache(), tokens: [3], modelName: "m", hash: "h3")
        store.putPrefixCache(makeCache(), tokens: [4], modelName: "m", hash: "h4")
        store.putPrefixCache(makeCache(), tokens: [5], modelName: "m", hash: "h5")
        #expect(!store.hasPrefixCache(modelName: "m", hash: "h1"))
        #expect(store.hasPrefixCache(modelName: "m", hash: "h2"))
        #expect(store.hasPrefixCache(modelName: "m", hash: "h3"))
        #expect(store.hasPrefixCache(modelName: "m", hash: "h4"))
        #expect(store.hasPrefixCache(modelName: "m", hash: "h5"))
    }

    @Test("prefix cache limit of 1 keeps only the newest entry")
    func prefixCacheLimitOne() {
        var store = KVCacheStore(ssdCacheDir: tempCacheDirectory(), maxPrefixCachesPerModel: 1)
        store.putPrefixCache(makeCache(), tokens: [1], modelName: "m", hash: "h1")
        store.putPrefixCache(makeCache(), tokens: [2], modelName: "m", hash: "h2")
        #expect(!store.hasPrefixCache(modelName: "m", hash: "h1"))
        #expect(store.hasPrefixCache(modelName: "m", hash: "h2"))
    }

    @Test("concurrent IO saves via shared CacheDiskCoordinator produce artifacts on disk")
    func concurrentIOSaves() async throws {
        let dir = tempCacheDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let coordinator = CacheDiskCoordinator()

        await withTaskGroup(of: Void.self) { group in
            for i in 0 ..< 5 {
                group.addTask {
                    var store = KVCacheStore(ssdCacheDir: dir, diskCoordinator: coordinator)
                    store._testPutSized(sessionId: "session-\(i)", modelName: "m", sizeBytes: 0)
                    store.saveToDisk(sessionId: "session-\(i)", cache: [KVCacheSimple()], tokens: [i], modelName: "m")
                    if let task = store.lastSaveTask {
                        await task.value
                    }
                }
            }
        }

        for i in 0 ..< 5 {
            let artifact = dir.appendingPathComponent("session-\(i).safetensors")
            #expect(
                FileManager.default.fileExists(atPath: artifact.path),
                "Expected artifact at \(artifact.path)"
            )
        }
    }

    @Test("getPrefixCache returns in-memory entry before disk write completes")
    func getPrefixCacheHitsInMemory() {
        var store = KVCacheStore(ssdCacheDir: tempCacheDirectory())
        store.putPrefixCache(makeCache(), tokens: [7, 8, 9], modelName: "m", hash: "h-mem")
        let result = store.getPrefixCache(modelName: "m", hash: "h-mem")
        #expect(result.0 != nil)
        #expect(result.1 == [7, 8, 9])
    }

    @Test("prefix cache lifecycle works with positive-offset ArraysCache")
    func prefixCacheLifecycleWithArraysCache() {
        guard hasMLXRuntime else { return }

        var store = KVCacheStore(ssdCacheDir: tempCacheDirectory())
        let arrays = ArraysCache(size: 4)
        arrays.offset = 8
        arrays.state = [MLX.zeros([1, 1, 8, 1])]
        store.putPrefixCache([arrays], tokens: [1, 2, 3], modelName: "m", hash: "arrays")

        #expect(store.hasPrefixCache(modelName: "m", hash: "arrays"))
        let result = store.getPrefixCache(modelName: "m", hash: "arrays")
        #expect(result.0 != nil)
        #expect(result.1 == [1, 2, 3])
    }

    @Test("prefix cache lifecycle works with positive-offset MambaCache")
    func prefixCacheLifecycleWithMambaCache() {
        guard hasMLXRuntime else { return }

        var store = KVCacheStore(ssdCacheDir: tempCacheDirectory())
        let mamba = MambaCache()
        mamba.offset = 6
        mamba.state = [MLX.zeros([1, 1, 6, 1]), MLX.zeros([1, 1, 6, 1])]
        store.putPrefixCache([mamba], tokens: [4, 5], modelName: "m", hash: "mamba")

        #expect(store.hasPrefixCache(modelName: "m", hash: "mamba"))
        let result = store.getPrefixCache(modelName: "m", hash: "mamba")
        #expect(result.0 != nil)
        #expect(result.1 == [4, 5])
    }

    @Test("prefix cache lifecycle works with positive-offset CacheList")
    func prefixCacheLifecycleWithCacheList() {
        guard hasMLXRuntime else { return }

        var store = KVCacheStore(ssdCacheDir: tempCacheDirectory())
        let arrays = ArraysCache(size: 4)
        arrays.offset = 5
        arrays.state = [MLX.zeros([1, 1, 5, 1])]
        let composite = CacheList(arrays)
        store.putPrefixCache([composite], tokens: [7], modelName: "m", hash: "cachelist")

        #expect(store.hasPrefixCache(modelName: "m", hash: "cachelist"))
        let result = store.getPrefixCache(modelName: "m", hash: "cachelist")
        #expect(result.0 != nil)
        #expect(result.1 == [7])
    }
}
