import Foundation

public enum LLMServerIdentity {
    /// Own client identity for every outbound provider request. Gateways
    /// such as OpenCode Go ask clients not to look like a generic SDK or
    /// HTTP library, and some block stock library user agents outright.
    public static let version: String = {
        let value = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard let value, !value.isEmpty else {
            return "dev"
        }
        return value
    }()

    public static let defaultUserAgent: String = "llmserverplus/\(version)"
}
