import NIOCore
import NIOHTTP1

/// Shared client-disconnect observation for the chat routes.
///
/// 499 is not a real HTTP status; it is the convention for "the client closed
/// the connection before the response was finished."
enum ChannelLiveness {
    static let clientClosedStatus = HTTPResponseStatus(statusCode: 499, reasonPhrase: "Client Closed Request")

    static func liveness(
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop
    ) -> @Sendable () async -> Bool {
        {
            await (try? eventLoop.submit { context.value.channel.isActive }.get()) ?? false
        }
    }

    static func awaitDisconnect(
        isChannelActive: @escaping @Sendable () async -> Bool
    ) async throws {
        while !Task.isCancelled {
            try await Task.sleep(nanoseconds: 500_000_000)
            if await !isChannelActive() {
                return
            }
        }
    }

    /// Runs `operation` while polling the channel, so a client that goes away stops
    /// the work instead of leaving it to finish against a dead socket.
    static func completeWithLiveness<T: Sendable>(
        context: NIOLoopBound<ChannelHandlerContext>?,
        eventLoop: EventLoop?,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        guard let context, let eventLoop else {
            return try await operation()
        }
        let isChannelActive = liveness(context: context, eventLoop: eventLoop)
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await awaitDisconnect(isChannelActive: isChannelActive)
                throw CancellationError()
            }
            guard let result = try await group.next() else { throw CancellationError() }
            group.cancelAll()
            return result
        }
    }
}
