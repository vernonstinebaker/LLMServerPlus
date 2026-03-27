import Foundation

public protocol InferenceProgress: Sendable {
    func prefillWillStart(tokenCount: Int) async
    func prefillDidFinish() async
}

public final class InferenceProgressManager: @unchecked Sendable, InferenceProgress {
    public static let shared = InferenceProgressManager()

    @MainActor public private(set) var prefillTokenCount: Int?
    @MainActor public private(set) var prefillStartedAt: Date?

    public init() {}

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

    public func prefillWillStart(tokenCount: Int) async {
        await MainActor.run { self.prefillWillStart(tokenCount: tokenCount) }
    }

    public func prefillDidFinish() async {
        await MainActor.run { self.prefillDidFinish() }
    }

    public func prefillWillStartAsync(tokenCount: Int) {
        Task { await self.prefillWillStart(tokenCount: tokenCount) }
    }

    public func prefillDidFinishAsync() {
        Task { await self.prefillDidFinish() }
    }
}
