import Foundation

/// A structured, client-facing signal that a remote provider cannot honor a
/// requested parameter or capability. Route handlers map this to a `4xx`
/// response instead of the generic `5xx` catch-all, so callers see which
/// control was not honored rather than an opaque server error.
public struct RemoteCapabilityError: Error, Sendable, CustomStringConvertible {
    public let provider: String
    public let capability: String
    public let reason: String

    public init(provider: String, capability: String, reason: String) {
        self.provider = provider
        self.capability = capability
        self.reason = reason
    }

    public var description: String {
        "\(provider) does not support \(capability): \(reason)"
    }
}
