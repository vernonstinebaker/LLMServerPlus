import Foundation
import MLX
import MLXLMCommon
import Testing
import Inference

@Suite("KVCacheStore Tests")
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

    @Test("put and get hot cache")
    func putAndGetHotCache() {
        var store = KVCacheStore(ssdCacheDir: tempCacheDirectory())
        store.putCache(sessionId: "s1", cache: makeCache(), tokens: [1, 2], modelName: "llama")
        let result = store.getCache(sessionId: "s1", modelName: "llama")
        #expect(result.0 != nil)
        #expect(result.1 == [1, 2])
    }

    @Test("model change invalidates session cache")
    func invalidatesOnModelChange() {
        var store = KVCacheStore(ssdCacheDir: tempCacheDirectory())
        store.putCache(sessionId: "s1", cache: makeCache(), tokens: nil, modelName: "a")
        let result = store.getCache(sessionId: "s1", modelName: "b")
        #expect(result.0 == nil)
    }

    @Test("ensure budget evicts least recently used")
    func ensureBudgetEvictsLRU() {
        var store = KVCacheStore(ssdCacheDir: tempCacheDirectory())
        store._testPutSized(sessionId: "s1", modelName: "m", sizeBytes: 1000)
        store._testPutSized(sessionId: "s2", modelName: "m", sizeBytes: 1000)
        store._testPutSized(sessionId: "s3", modelName: "m", sizeBytes: 1000)
        _ = store.getCache(sessionId: "s2", modelName: "m")
        _ = store.getCache(sessionId: "s3", modelName: "m")
        store.ensureBudget(2001)
        #expect(store.totalHotBytes <= 2001)
        #expect(store.getCache(sessionId: "s1", modelName: "m").0 == nil)
    }

    @Test("invalidate model removes all sessions for model")
    func invalidateModelRemovesSessions() {
        var store = KVCacheStore(ssdCacheDir: tempCacheDirectory())
        store.putCache(sessionId: "a", cache: makeCache(), tokens: nil, modelName: "m1")
        store.putCache(sessionId: "b", cache: makeCache(), tokens: nil, modelName: "m1")
        store.putCache(sessionId: "c", cache: makeCache(), tokens: nil, modelName: "m2")

        store.invalidateModel("m1")

        #expect(store.getCache(sessionId: "a", modelName: "m1").0 == nil)
        #expect(store.getCache(sessionId: "b", modelName: "m1").0 == nil)
        #expect(store.getCache(sessionId: "c", modelName: "m2").0 != nil)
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

    @Test("prefix key differs by model and hash")
    func prefixKeyDiffers() {
        #expect(KVCacheStore.prefixKey(modelName: "llama", hash: "a") != KVCacheStore.prefixKey(modelName: "llama", hash: "b"))
        #expect(KVCacheStore.prefixKey(modelName: "llama", hash: "a") != KVCacheStore.prefixKey(modelName: "gemma", hash: "a"))
    }

    @Test("compute budget has floor")
    func computeBudgetFloor() {
        let huge = Int64(ProcessInfo.processInfo.physicalMemory) * 2
        #expect(KVCacheStore.computeBudget(modelWeightsBytes: huge) == 512 * 1024 * 1024)
    }

    @Test("valid cache recognizes hybrid cache")
    func validCacheRecognizesHybrid() {
        guard hasMLXRuntime else { return }

        let mamba = MambaCache()
        mamba.state = [MLX.zeros([1]), MLX.zeros([1])]
        let kv = KVCacheSimple()
        kv.state = [MLX.zeros([1, 1, 8, 1]), MLX.zeros([1, 1, 8, 1])]
        #expect(KVCacheStore._testIsValidCache([mamba, kv]))
    }

    @Test("deep copy cache clones KVCacheSimple")
    func deepCopyCacheClonesKVCacheSimple() {
        guard hasMLXRuntime else { return }

        let src = KVCacheSimple()
        src.state = [MLX.zeros([1, 1, 4, 1]), MLX.zeros([1, 1, 4, 1])]

        let copies = KVCacheStore.deepCopyCache([src])
        #expect(copies.count == 1)
        guard let copy = copies[0] as? KVCacheSimple else {
            Issue.record("Expected KVCacheSimple copy")
            return
        }
        #expect(copy !== src)
        #expect(copy.offset == src.offset)
    }

    @Test("deep copy cache clones mamba cache")
    func deepCopyCacheClonesMambaCache() {
        guard hasMLXRuntime else { return }

        let src = MambaCache()
        src.state = [MLX.zeros([2, 4]), MLX.zeros([2, 4])]

        let copies = KVCacheStore.deepCopyCache([src])
        #expect(copies.count == 1)
        guard let copy = copies[0] as? MambaCache else {
            Issue.record("Expected MambaCache copy")
            return
        }
        #expect(copy !== src)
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
}
