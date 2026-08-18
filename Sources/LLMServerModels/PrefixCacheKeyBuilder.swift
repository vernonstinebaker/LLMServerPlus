import CryptoKit
import Foundation

public enum PrefixCacheKeyBuilder {
    public static func cacheKey(
        systemContent: String,
        toolNames: [String],
        prefixTokens: [Int],
        policy: PrefixCachePolicy
    ) -> String {
        let tokensForKey = policy.maxPrefixKeyTokens > 0
            ? Array(prefixTokens.prefix(policy.maxPrefixKeyTokens))
            : []
        return computePrefixHash(
            systemContent: systemContent,
            toolNames: toolNames,
            prefixTokens: tokensForKey
        )
    }

    public static func computePrefixHash(
        systemContent: String,
        toolNames: [String],
        prefixTokens: [Int] = []
    ) -> String {
        let tools = toolNames.sorted().joined(separator: "\0")
        var combined = Data((systemContent + "\0" + tools).utf8)
        if !prefixTokens.isEmpty {
            combined.append(0)
            for token in prefixTokens {
                withUnsafeBytes(of: Int32(truncatingIfNeeded: token).littleEndian) {
                    combined.append(contentsOf: $0)
                }
            }
        }
        let digest = SHA256.hash(data: combined)
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}
