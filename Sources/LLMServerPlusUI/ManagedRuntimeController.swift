import LLMServerCLI

actor ManagedRuntimeController {
    private var handle: DetachedServerHandle?
    private var watchTask: Task<Void, Never>?

    func install(_ handle: DetachedServerHandle, onUnexpectedTermination: @escaping @Sendable (Int32?) -> Void) {
        watchTask?.cancel()
        self.handle = handle
        watchTask = Task { [weak self] in
            await handle.waitForTermination()
            guard let self else { return }
            let wasUnexpected = await consumeHandleIfPresent()
            if wasUnexpected {
                onUnexpectedTermination(handle.terminationStatus)
            }
        }
    }

    func stop() async {
        watchTask?.cancel()
        watchTask = nil
        guard let handle else { return }
        self.handle = nil
        await handle.stop()
    }

    private func consumeHandleIfPresent() -> Bool {
        guard handle != nil else { return false }
        handle = nil
        return true
    }
}
