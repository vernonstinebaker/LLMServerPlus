import Foundation

public final class InferenceProgressManager: @unchecked Sendable {
    public static let shared = InferenceProgressManager()

    @MainActor public private(set) var prefillTokenCount: Int?
    @MainActor public private(set) var prefillStartedAt: Date?

    public init() {}

    #if DEBUG
        public static func _testMake() -> InferenceProgressManager {
            InferenceProgressManager()
        }
    #endif

    @MainActor public func prefillWillStart(tokenCount: Int) {
        if prefillTokenCount == nil {
            prefillStartedAt = Date()
        }
        prefillTokenCount = tokenCount
    }

    @MainActor public func prefillDidFinish() {
        prefillTokenCount = nil
        prefillStartedAt = nil
    }

    public func prefillWillStartAsync(tokenCount: Int) {
        Task { @MainActor in
            self.prefillWillStart(tokenCount: tokenCount)
        }
    }

    public func prefillDidFinishAsync() {
        Task { @MainActor in
            self.prefillDidFinish()
        }
    }
}
