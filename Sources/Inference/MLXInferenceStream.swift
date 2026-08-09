import MLX
@preconcurrency import MLXLMCommon

enum MLXInferenceStream {
    static let cpu = Stream.cpu
    static let gpu = Stream.gpu

    static func withDefaultStream<R>(_ body: () throws -> R) rethrows -> R {
        try body()
    }

    static func withDefaultStream<R>(_ body: () async throws -> R) async rethrows -> R {
        try await body()
    }

    static func withLock<R>(_ body: () throws -> R) rethrows -> R {
        try MLXExecutionCoordinator.withLock(body)
    }
}
