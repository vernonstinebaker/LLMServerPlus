import Foundation
import LLMServerModels
import NIOCore
import NIOHTTP1
import os.log

public enum SSEStream {
    public static func writeHeaders(
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        corsHeaders: [(String, String)]
    ) {
        eventLoop.execute {
            let context = context.value
            guard context.channel.isActive else { return }
            var head = HTTPResponseHead(version: .http1_1, status: .ok)
            var headers = HTTPHeaders()
            headers.add(name: "Content-Type", value: "text/event-stream")
            headers.add(name: "Cache-Control", value: "no-cache, no-transform")
            headers.add(name: "Connection", value: "keep-alive")
            headers.add(name: "X-Accel-Buffering", value: "no")
            headers.add(name: "Transfer-Encoding", value: "chunked")
            for (name, value) in corsHeaders {
                headers.add(name: name, value: value)
            }
            head.headers = headers
            context.write(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
            context.flush()
        }
    }

    public static func writeChunk(_ json: String, context: NIOLoopBound<ChannelHandlerContext>, eventLoop: EventLoop) {
        eventLoop.execute {
            let context = context.value
            guard context.channel.isActive else { return }
            var buffer = context.channel.allocator.buffer(capacity: json.utf8.count + 20)
            buffer.writeString("data: ")
            buffer.writeString(json)
            buffer.writeString("\n\n")
            context.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
            context.flush()
        }
    }

    @discardableResult
    public static func writeChunk<T: Encodable>(
        _ value: T,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop
    ) -> Bool {
        guard let json = try? JSONCoding.encodeString(value) else {
            os_log(.error, "SSEStream: failed to encode chunk of type %{public}@", String(describing: T.self))
            return false
        }
        writeChunk(json, context: context, eventLoop: eventLoop)
        return true
    }

    public static func writeDone(context: NIOLoopBound<ChannelHandlerContext>, eventLoop: EventLoop) {
        eventLoop.execute {
            let context = context.value
            guard context.channel.isActive else { return }
            var buffer = context.channel.allocator.buffer(capacity: 20)
            buffer.writeString("data: [DONE]\n\n")
            context.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
            context.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil as HTTPHeaders?)), promise: nil)
        }
    }

    public static func writeComment(
        _ comment: String,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop
    ) {
        eventLoop.execute {
            let context = context.value
            guard context.channel.isActive else { return }
            var buffer = context.channel.allocator.buffer(capacity: comment.utf8.count + 4)
            buffer.writeString(": ")
            buffer.writeString(comment)
            buffer.writeString("\n\n")
            context.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
            context.flush()
        }
    }

    public static func writeError(
        _ message: String,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop
    ) {
        let escaped = jsonEscape(message)
        let errorJSON = #"{"error":{"message":"\#(escaped)","type":"server_error"}}"#
        writeChunk(errorJSON, context: context, eventLoop: eventLoop)
    }

    public static func jsonEscape(_ string: String) -> String {
        var result = String()
        result.reserveCapacity(string.utf16.count)
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\\":
                result.append("\\\\")
            case "\"":
                result.append("\\\"")
            case "\n":
                result.append("\\n")
            case "\r":
                result.append("\\r")
            case "\t":
                result.append("\\t")
            case "\u{08}":
                result.append("\\b")
            case "\u{0C}":
                result.append("\\f")
            default:
                if scalar.value < 0x20 {
                    result.append(String(format: "\\u%04X", scalar.value))
                } else {
                    result.append(Character(scalar))
                }
            }
        }
        return result
    }
}

public extension SSEStream {
    final class BufferedWriter: @unchecked Sendable {
        private let context: NIOLoopBound<ChannelHandlerContext>?
        private let eventLoop: (any EventLoop)?
        private let flushThresholdBytes: Int
        private let allocator: ByteBufferAllocator
        private let emitBody: ((ByteBuffer) -> Void)?
        private var buffer: ByteBuffer
        private var isClosed = false

        public init(
            context: NIOLoopBound<ChannelHandlerContext>,
            eventLoop: any EventLoop,
            flushThresholdBytes: Int = 1,
            emitBody: ((ByteBuffer) -> Void)? = nil
        ) {
            self.context = context
            self.eventLoop = eventLoop
            self.flushThresholdBytes = flushThresholdBytes
            allocator = ByteBufferAllocator()
            self.emitBody = emitBody
            buffer = allocator.buffer(capacity: max(flushThresholdBytes, 256))
        }

        public init(
            flushThresholdBytes: Int = 1,
            emitBody: @escaping (ByteBuffer) -> Void
        ) {
            context = nil
            eventLoop = nil
            self.flushThresholdBytes = flushThresholdBytes
            allocator = ByteBufferAllocator()
            self.emitBody = emitBody
            buffer = allocator.buffer(capacity: 256)
        }

        public func writeComment(_ comment: String) {
            runOnEventLoop {
                guard !self.isClosed else { return }
                self.buffer.writeString(": ")
                self.buffer.writeString(comment)
                self.buffer.writeString("\n\n")
                self.flushOnEventLoop()
            }
        }

        public func writeChunk(_ json: String) {
            runOnEventLoop {
                guard !self.isClosed else { return }
                self.buffer.writeString("data: ")
                self.buffer.writeString(json)
                self.buffer.writeString("\n\n")

                if self.buffer.readableBytes >= self.flushThresholdBytes {
                    self.flushOnEventLoop()
                }
            }
        }

        public func flush() {
            runOnEventLoop {
                self.flushOnEventLoop()
            }
        }

        public func writeDone() {
            runOnEventLoop {
                guard !self.isClosed else { return }
                self.flushOnEventLoop()
                self.isClosed = true
                guard self.emitBody == nil, let context = self.context else { return }
                let channelContext = context.value
                guard channelContext.channel.isActive else { return }
                var doneBuffer = channelContext.channel.allocator.buffer(capacity: 20)
                doneBuffer.writeString("data: [DONE]\n\n")
                channelContext.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(doneBuffer))), promise: nil)
                channelContext.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil as HTTPHeaders?)), promise: nil)
            }
        }

        private func runOnEventLoop(_ operation: @escaping @Sendable () -> Void) {
            guard let eventLoop else {
                operation()
                return
            }
            if eventLoop.inEventLoop {
                operation()
            } else {
                eventLoop.execute(operation)
            }
        }

        private func flushOnEventLoop() {
            guard !isClosed, buffer.readableBytes > 0 else { return }

            let chunk = buffer
            buffer = allocator.buffer(capacity: max(flushThresholdBytes, 256))

            if let emitBody {
                emitBody(chunk)
                return
            }

            guard let context else { return }
            let channelContext = context.value
            guard channelContext.channel.isActive else { return }
            channelContext.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(chunk))), promise: nil)
            channelContext.flush()
        }
    }
}
