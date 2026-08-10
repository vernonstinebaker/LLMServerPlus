import Foundation

public struct ModelsDiagnostics: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable {
        case active
        case available
        case unsupported
    }

    public struct Entry: Codable, Sendable, Equatable {
        public let model: ModelInfo
        public let status: Status

        public init(model: ModelInfo, status: Status) {
            self.model = model
            self.status = status
        }
    }

    public let activeModelID: String?
    public let models: [Entry]
    public let limitation: String

    public init(models: [ModelInfo], activeModelID: String?) {
        self.activeModelID = activeModelID
        self.models = models.map { model in
            let status: Status = if model.id == activeModelID {
                .active
            } else if model.capabilities.unsupportedReason != nil {
                .unsupported
            } else {
                .available
            }
            return Entry(model: model, status: status)
        }
        limitation = "Active model identifies the most recently accepted local request; loaded-cache residency is not reported."
    }
}
