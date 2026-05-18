import Foundation

private let mlxTestSerializationQueue = DispatchQueue(label: "llmserverplus.inference.mlx-test-serializer")

final class MLXTestSerializationToken {
    private let done: DispatchSemaphore
    private var unlocked = false

    init(done: DispatchSemaphore) {
        self.done = done
    }

    func unlock() {
        guard !unlocked else { return }
        unlocked = true
        done.signal()
    }

    deinit {
        unlock()
    }
}

func lockSerializedMLXTest() -> MLXTestSerializationToken {
    let started = DispatchSemaphore(value: 0)
    let done = DispatchSemaphore(value: 0)
    mlxTestSerializationQueue.async {
        started.signal()
        done.wait()
    }
    started.wait()
    return MLXTestSerializationToken(done: done)
}
