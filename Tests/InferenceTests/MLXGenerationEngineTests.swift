import Foundation
import MLX
import MLXLMCommon
import Testing
import Inference

@Suite("MLXGenerationEngine Tests")
struct MLXGenerationEngineTests {
    private var hasMLXRuntime: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1"
    }

    @Test("effective cache offset returns zero for empty cache")
    func emptyCacheOffset() {
        #expect(effectiveCacheOffset([]) == 0)
    }

    @Test("effective cache offset skips arrays cache")
    func hybridCacheOffset() {
        guard hasMLXRuntime else { return }

        let mamba = MambaCache()
        let kv = KVCacheSimple()
        kv.state = [MLX.zeros([1, 1, 4, 1]), MLX.zeros([1, 1, 4, 1])]
        #expect(effectiveCacheOffset([mamba, kv]) == 4)
    }
}
