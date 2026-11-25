import Foundation

public enum LLMServerIdentity {
    /// Own client identity for every outbound provider request. Gateways
    /// such as OpenCode Go ask clients not to look like a generic SDK or
    /// HTTP library, and some block stock library user agents outright.
    public static let defaultUserAgent: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard let version, !version.isEmpty else {
            return "llmserverplus/dev"
        }
        return "llmserverplus/\(version)"
    }()
}
