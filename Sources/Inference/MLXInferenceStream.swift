import MLX
@preconcurrency import MLXLMCommon

enum MLXInferenceStream {
    static let cpu = Stream.threadUnsafe(.cpu)
    static let gpu = Stream.threadUnsafe(.gpu)

    static func withDefaultStream<R>(_ body: () throws -> R) rethrows -> R {
        try Stream.withDefaultStreams([.cpu: cpu, .gpu: gpu], body)
    }

    static func withDefaultStream<R>(_ body: () async throws -> R) async rethrows -> R {
        try await Stream.withDefaultStreams([.cpu: cpu, .gpu: gpu], body)
    }

    static func withLock<R>(_ body: () throws -> R) rethrows -> R {
        try MLXExecutionCoordinator.withLock(body)
    }
}
