import Foundation
import MCP
import NIOCore
import NIOHTTP1

public enum MCPTransportAdapter {
    static func handleRequest(
        request: RouteRequestContext,
        mcpService: any MCPService
    ) async {
        var stringHeaders: [String: String] = [:]
        for (key, value) in request.head.headers {
            stringHeaders[key] = value
        }

        let response = await mcpService.handleProxyRequest(
            method: request.head.method.rawValue,
            path: request.head.uri,
            headers: stringHeaders,
            body: request.bodyData
        )
        guard let response else {
            writeJSONResponse(
                status: .serviceUnavailable,
                headers: [:],
                body: #"{"error":"Internal Error"}"#,
                includeCORS: true,
                request: request
            )
            return
        }

        var finalHeaders = response.headers
        for (key, value) in request.corsHeaders {
            finalHeaders[key] = value
        }
        await writeProxyResponse(response, headers: finalHeaders, request: request)
    }

    private static func writeProxyResponse(
        _ response: MCP.HTTPResponse,
        headers: [String: String],
        request: RouteRequestContext
    ) async {
        let status = HTTPResponseStatus(statusCode: response.statusCode)
        switch response.body {
        case .empty:
            writeJSONResponse(status: status, headers: headers, body: "", includeCORS: false, request: request)
        case let .data(data):
            let body = String(data: data, encoding: .utf8) ?? ""
            writeJSONResponse(status: status, headers: headers, body: body, includeCORS: false, request: request)
        case let .stream(asyncStream):
            await writeStream(
                asyncStream: asyncStream,
                headers: headers,
                ctxBound: request.ctxBound,
                loop: request.loop
            )
        }
    }

    private static func writeJSONResponse(
        status: HTTPResponseStatus,
        headers: [String: String],
        body: String,
        includeCORS: Bool,
        request: RouteRequestContext
    ) {
        request.loop.execute {
            let ctx = request.ctxBound.value
            guard ctx.channel.isActive else { return }

            var head = HTTPResponseHead(version: .http1_1, status: status)
            var nioHeaders = HTTPHeaders()
            for (key, value) in headers {
                nioHeaders.add(name: key, value: value)
            }
            if includeCORS {
                for (key, value) in request.corsHeaders {
                    nioHeaders.add(name: key, value: value)
                }
            }

            var buffer = ctx.channel.allocator.buffer(capacity: body.utf8.count)
            buffer.writeString(body)
            nioHeaders.add(name: "Content-Length", value: String(buffer.readableBytes))
            nioHeaders.replaceOrAdd(name: "Connection", value: request.closeAfter ? "close" : "keep-alive")
            head.headers = nioHeaders

            ctx.write(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
            ctx.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
            let writeFuture = ctx.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil)))
            if request.closeAfter {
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
    ) async {
        let forwardingTask = await withCheckedContinuation { (continuation: CheckedContinuation<
            Task<Void, Never>?,
            Never
        >) in
            loop.execute {
                let ctx = ctxBound.value
                let task = Task {
                    await forwardStream(asyncStream, ctxBound: ctxBound, loop: loop)
                }
                guard ctx.channel.isActive else {
                    task.cancel()
                    continuation.resume(returning: nil)
                    return
                }

                var head = HTTPResponseHead(version: .http1_1, status: .ok)
                var nioHeaders = HTTPHeaders()
                for (key, value) in headers {
                    nioHeaders.add(name: key, value: value)
                }
                nioHeaders.add(name: "Transfer-Encoding", value: "chunked")
                nioHeaders.replaceOrAdd(name: "Connection", value: "close")
                head.headers = nioHeaders

                ctx.writeAndFlush(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
                ctx.channel.closeFuture.whenComplete { _ in task.cancel() }
                continuation.resume(returning: task)
            }
        }

        guard let forwardingTask else { return }
        await withTaskCancellationHandler(operation: {
            await forwardingTask.value
        }, onCancel: {
            forwardingTask.cancel()
        })
    }

    private static func forwardStream(
        _ asyncStream: AsyncThrowingStream<Data, Error>,
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop
    ) async {
        do {
            for try await chunk in asyncStream {
                loop.execute {
                    let ctx = ctxBound.value
                    guard ctx.channel.isActive else { return }
                    var buffer = ctx.channel.allocator.buffer(capacity: chunk.count)
                    buffer.writeBytes(chunk)
                    ctx.writeAndFlush(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
                }
            }
        } catch is CancellationError {
            return
        } catch {
            // Stream failed after headers were written; close cleanly.
        }

        loop.execute {
            let ctx = ctxBound.value
            guard ctx.channel.isActive else { return }
            let loopBoundContext = ctx.loopBound
            ctx.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil))).whenComplete { _ in
                loopBoundContext.value.close(promise: nil)
            }
        }
    }
}
