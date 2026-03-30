@preconcurrency import MLXLMCommon

final class CacheBox: @unchecked Sendable {
    let cache: [any KVCache]

    init(_ cache: [any KVCache]) {
        self.cache = cache
    }
}
