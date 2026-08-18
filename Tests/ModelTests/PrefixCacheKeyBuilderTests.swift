import Foundation
import LLMServerModels
import Testing

struct PrefixCacheKeyBuilderTests {
    @Test("identical history prefix produces identical hash")
    func identicalHistoryProducesSameHash() {
        let tokens = [1, 2, 3, 100, 200]
        let policy = PrefixCachePolicy(maxPrefixKeyTokens: 512)
        let h1 = PrefixCacheKeyBuilder.cacheKey(
            systemContent: "sys",
            toolNames: [],
            prefixTokens: tokens,
            policy: policy
        )
        let h2 = PrefixCacheKeyBuilder.cacheKey(
            systemContent: "sys",
            toolNames: [],
            prefixTokens: tokens,
            policy: policy
        )
        #expect(h1 == h2)
    }

    @Test("different conversation history produces different hash")
    func differentHistoryProducesDifferentHash() {
        let policy = PrefixCachePolicy(maxPrefixKeyTokens: 512)
        let h1 = PrefixCacheKeyBuilder.cacheKey(
            systemContent: "sys",
            toolNames: [],
            prefixTokens: [1, 2, 3],
            policy: policy
        )
        let h2 = PrefixCacheKeyBuilder.cacheKey(
            systemContent: "sys",
            toolNames: [],
            prefixTokens: [1, 2, 4],
            policy: policy
        )
        #expect(h1 != h2)
    }

    @Test("maxPrefixKeyTokens zero ignores conversation tokens")
    func systemPromptOnlyKeyIgnoresConversationTokens() {
        let policy = PrefixCachePolicy(maxPrefixKeyTokens: 0)
        let h1 = PrefixCacheKeyBuilder.cacheKey(
            systemContent: "You are helpful.",
            toolNames: ["search"],
            prefixTokens: [10, 20, 30],
            policy: policy
        )
        let h2 = PrefixCacheKeyBuilder.cacheKey(
            systemContent: "You are helpful.",
            toolNames: ["search"],
            prefixTokens: [99, 88, 77],
            policy: policy
        )
        #expect(h1 == h2)
    }

    @Test("maxPrefixKeyTokens zero still distinguishes system prompts and tools")
    func systemPromptOnlyKeyUsesSystemAndTools() {
        let policy = PrefixCachePolicy(maxPrefixKeyTokens: 0)
        let h1 = PrefixCacheKeyBuilder.cacheKey(
            systemContent: "You are helpful.",
            toolNames: ["search"],
            prefixTokens: [1, 2, 3],
            policy: policy
        )
        let h2 = PrefixCacheKeyBuilder.cacheKey(
            systemContent: "You are terse.",
            toolNames: ["search"],
            prefixTokens: [1, 2, 3],
            policy: policy
        )
        let h3 = PrefixCacheKeyBuilder.cacheKey(
            systemContent: "You are helpful.",
            toolNames: ["browse"],
            prefixTokens: [1, 2, 3],
            policy: policy
        )
        #expect(h1 != h2)
        #expect(h1 != h3)
    }

    @Test("prefix truncation applies maxPrefixKeyTokens limit")
    func prefixTruncationAppliesLimit() {
        let tokens = [5, 10, 15, 20]
        let shortPolicy = PrefixCachePolicy(maxPrefixKeyTokens: 2)
        let longPolicy = PrefixCachePolicy(maxPrefixKeyTokens: 4)
        let shortHash = PrefixCacheKeyBuilder.cacheKey(
            systemContent: "",
            toolNames: [],
            prefixTokens: tokens,
            policy: shortPolicy
        )
        let longHash = PrefixCacheKeyBuilder.cacheKey(
            systemContent: "",
            toolNames: [],
            prefixTokens: tokens,
            policy: longPolicy
        )
        #expect(shortHash != longHash)
    }

    @Test("hash output is a 32-character hex string")
    func hashOutputLength() {
        let policy = PrefixCachePolicy()
        let hash = PrefixCacheKeyBuilder.cacheKey(
            systemContent: "sys",
            toolNames: [],
            prefixTokens: [1, 2, 3],
            policy: policy
        )
        #expect(hash.count == 32)
        // swiftformat:disable:next preferKeyPath — keyPath syntax causes #expect macro to fail due to rethrowing
        #expect(hash.allSatisfy { $0.isHexDigit })
    }
}
