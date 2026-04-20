import Foundation
import LLMServerCLI
import LLMServerModels
import Testing

struct DetachedServerHandleTests {
    @Test("waitForTermination returns when stream is finished")
    func waitForTerminationReturns() async {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let handle = DetachedServerHandle(
            config: ServerConfig(),
            stop: {},
            waitForTermination: { for await _ in stream {} }
        )
        continuation.finish()
        await handle.waitForTermination()
    }

    @Test("waitForTermination resolves after real process exits")
    func waitForTerminationWithRealProcess() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["0.05"]

        let (stream, continuation) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in
            continuation.finish()
        }

        let handle = DetachedServerHandle(
            config: ServerConfig(),
            stop: {},
            waitForTermination: { for await _ in stream {} }
        )

        try process.run()
        await handle.waitForTermination()
        #expect(!process.isRunning)
    }
}
