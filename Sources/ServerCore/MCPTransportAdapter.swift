import Foundation
import Inference
import MCP
import NIOCore
import NIOHTTP1

public enum MCPTransportAdapter {
    public static func handleRequest(
        method: HTTPMethod,
        path: String,
        headers: HTTPHeaders,
        bodyData: Data?,
        mcpService: any MCPService,
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop,
        corsHeaders: [(String, String)],
        closeAfter: Bool
    ) async {
        var stringHeaders: [String: String] = [:]
        for (key, value) in headers {
            stringHeaders[key] = value
        }

        let response = await mcpService.handleProxyRequest(
            method: method.rawValue,
            path: path,
            headers: stringHeaders,
            body: bodyData
        )
        guard let response else {
            writeSimpleError(
                ctxBound: ctxBound,
                loop: loop,
                cors: corsHeaders,
                code: .serviceUnavailable,
                closeAfter: closeAfter
            )
            return
        }

        // Apply CORS headers down to the response headers
        var finalHeaders = response.headers
        for (key, value) in corsHeaders {
            finalHeaders[key] = value
        }

        switch response {
        case .accepted:
            writeSimpleJSON(
                status: .accepted,
                headers: finalHeaders,
                body: "",
                cors: [],
                ctxBound: ctxBound,
                loop: loop,
                closeAfter: closeAfter
            )
        case .ok:
            writeSimpleJSON(
                status: .ok,
                headers: finalHeaders,
                body: "",
                cors: [],
                ctxBound: ctxBound,
                loop: loop,
                closeAfter: closeAfter
            )
        case let .data(data, _):
            let bodyStr = String(data: data, encoding: .utf8) ?? ""
            writeSimpleJSON(
                status: .ok,
                headers: finalHeaders,
                body: bodyStr,
                cors: [],
                ctxBound: ctxBound,
                loop: loop,
                closeAfter: closeAfter
            )
        case let .error(statusCode, _, _, _):
            let code = HTTPResponseStatus(statusCode: statusCode)
            let bytes = response.bodyData ?? Data()
            let bodyStr = String(data: bytes, encoding: .utf8) ?? ""
            writeSimpleJSON(
                status: code,
                headers: finalHeaders,
                body: bodyStr,
                cors: [],
                ctxBound: ctxBound,
                loop: loop,
                closeAfter: closeAfter
            )
        case let .stream(asyncStream, _):
            writeStream(asyncStream: asyncStream, headers: finalHeaders, ctxBound: ctxBound, loop: loop)
        }
    }

    private static func writeSimpleError(
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop,
        cors: [(String, String)],
        code: HTTPResponseStatus,
        closeAfter: Bool
    ) {
        writeSimpleJSON(
            status: code,
            headers: [:],
            body: #"{"error":"Internal Error"}"#,
            cors: cors,
            ctxBound: ctxBound,
            loop: loop,
            closeAfter: closeAfter
        )
    }

    private static func writeSimpleJSON(
        status: HTTPResponseStatus,
        headers: [String: String],
        body: String,
        cors: [(String, String)],
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop,
        closeAfter: Bool
    ) {
        loop.execute {
            let ctx = ctxBound.value
            guard ctx.channel.isActive else { return }

            var head = HTTPResponseHead(version: .http1_1, status: status)
            var nioHeaders = HTTPHeaders()
            for (k, v) in headers {
                nioHeaders.add(name: k, value: v)
            }
            for (k, v) in cors {
                nioHeaders.add(name: k, value: v)
            }

            var buffer = ctx.channel.allocator.buffer(capacity: body.utf8.count)
            buffer.writeString(body)
            nioHeaders.add(name: "Content-Length", value: String(buffer.readableBytes))
            nioHeaders.replaceOrAdd(name: "Connection", value: closeAfter ? "close" : "keep-alive")
            head.headers = nioHeaders

            ctx.write(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
            ctx.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
            let writeFuture = ctx.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil)))
            if closeAfter {
                let loopBoundContext = ctx.loopBound
                writeFuture.whenComplete { _ in loopBoundContext.value.close(promise: nil) }
            }
        }
    }

    private static func writeStream(
        asyncStream: AsyncThrowingStream<Data, Error>,
        headers: [String: String],
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop
    ) {
        // The forwarding task is owned by the connection: closing the channel
        // cancels it, which terminates the source stream and stops writes.
        let forwardingTask = Task {
            do {
                for try await eventData in asyncStream {
                    let chunk = eventData
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        var buffer = ctx.channel.allocator.buffer(capacity: chunk.count)
                        buffer.writeBytes(chunk)
                        ctx.writeAndFlush(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
                    }
                }
            } catch is CancellationError {
                // Channel closed or client disconnected; nothing to finish.
                return
            } catch {
                // Ignore disconnect errors
            }

            loop.execute {
                let ctx = ctxBound.value
                guard ctx.channel.isActive else { return }
                ctx.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil)), promise: nil)
                ctx.close(promise: nil)
            }
        }

        loop.execute {
            let ctx = ctxBound.value
            guard ctx.channel.isActive else {
                forwardingTask.cancel()
                return
            }

            var head = HTTPResponseHead(version: .http1_1, status: .ok)
            var nioHeaders = HTTPHeaders()
            for (k, v) in headers {
                nioHeaders.add(name: k, value: v)
            }
            // For SSE streams, make sure we have the correct tracking
            nioHeaders.add(name: "Transfer-Encoding", value: "chunked")
            head.headers = nioHeaders

            ctx.writeAndFlush(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
            ctx.channel.closeFuture.whenComplete { _ in forwardingTask.cancel() }
        }
    }
}
