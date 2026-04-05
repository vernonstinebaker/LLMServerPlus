import Foundation
import Inference
import Testing

struct PrefixHashTokenExtensionTests {
    @Test("identical history prefix produces identical hash")
    func identicalHistoryProducesSameHash() {
        let tokens = [1, 2, 3, 100, 200]
        let h1 = computePrefixHash(systemContent: "sys", toolNames: [], prefixTokens: tokens)
        let h2 = computePrefixHash(systemContent: "sys", toolNames: [], prefixTokens: tokens)
        #expect(h1 == h2)
    }

    @Test("different conversation history produces different hash")
    func differentHistoryProducesDifferentHash() {
        let h1 = computePrefixHash(systemContent: "sys", toolNames: [], prefixTokens: [1, 2, 3])
        let h2 = computePrefixHash(systemContent: "sys", toolNames: [], prefixTokens: [1, 2, 4])
        #expect(h1 != h2)
    }

    @Test("same system prompt different conversation produces different hash")
    func sameSystemDifferentConversation() {
        let h1 = computePrefixHash(systemContent: "You are helpful.", toolNames: [], prefixTokens: [10, 20])
        let h2 = computePrefixHash(systemContent: "You are helpful.", toolNames: [], prefixTokens: [10, 30])
        #expect(h1 != h2)
    }

    @Test("empty prefixTokens is backward compatible with no-token call")
    func emptyTokensMatchesLegacyCall() {
        let legacy = computePrefixHash(systemContent: "sys", toolNames: ["tool_a"])
        let extended = computePrefixHash(systemContent: "sys", toolNames: ["tool_a"], prefixTokens: [])
        #expect(legacy == extended)
    }

    @Test("token order matters for the hash")
    func tokenOrderMatters() {
        let h1 = computePrefixHash(systemContent: "sys", toolNames: [], prefixTokens: [1, 2, 3])
        let h2 = computePrefixHash(systemContent: "sys", toolNames: [], prefixTokens: [3, 2, 1])
        #expect(h1 != h2)
    }

    @Test("prefix truncation: first N tokens hash equals full token hash when N == full length")
    func prefixTruncationFullLength() {
        let tokens = [5, 10, 15, 20]
        let h1 = computePrefixHash(systemContent: "", toolNames: [], prefixTokens: tokens)
        let h2 = computePrefixHash(systemContent: "", toolNames: [], prefixTokens: Array(tokens.prefix(tokens.count)))
        #expect(h1 == h2)
    }

    @Test("prefix truncation: shorter prefix produces different hash than longer")
    func prefixTruncationShortVsLong() {
        let tokens = [5, 10, 15, 20]
        let h1 = computePrefixHash(systemContent: "", toolNames: [], prefixTokens: Array(tokens.prefix(2)))
        let h2 = computePrefixHash(systemContent: "", toolNames: [], prefixTokens: tokens)
        #expect(h1 != h2)
    }

    @Test("hash output is a 32-character hex string")
    func hashOutputLength() {
        let h = computePrefixHash(systemContent: "sys", toolNames: [], prefixTokens: [1, 2, 3])
        #expect(h.count == 32)
        // swiftformat:disable:next preferKeyPath — keyPath syntax causes #expect macro to fail due to rethrowing
        #expect(h.allSatisfy { $0.isHexDigit })
    }

    @Test("token boundary: value 0 token does not collide with NUL separator")
    func zeroTokenDoesNotCollideWithSeparator() {
        let h1 = computePrefixHash(systemContent: "sys", toolNames: [], prefixTokens: [0])
        let h2 = computePrefixHash(systemContent: "sys\0", toolNames: [], prefixTokens: [])
        #expect(h1 != h2)
    }
}
