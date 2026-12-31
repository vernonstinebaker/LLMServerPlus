import NIOCore
import NIOEmbedded
import NIOHTTP1
@testable import ServerCore
import Testing

private final class ContextCaptureHandler: ChannelDuplexHandler {
    typealias InboundIn = ByteBuffer
    typealias OutboundIn = HTTPServerResponsePart
    typealias OutboundOut = HTTPServerResponsePart

    var capturedContext: ChannelHandlerContext?

    func handlerAdded(context: ChannelHandlerContext) {
        capturedContext = context
    }
}

private final class OutboundRecorder: ChannelDuplexHandler {
    typealias InboundIn = ByteBuffer
    typealias OutboundIn = HTTPServerResponsePart
    typealias OutboundOut = HTTPServerResponsePart

    private final class Box: @unchecked Sendable {
        var parts: [HTTPServerResponsePart] = []
    }

    private let box = Box()

    var parts: [HTTPServerResponsePart] {
        box.parts
    }

    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        box.parts.append(Self.unwrapOutboundIn(data))
        context.write(data, promise: promise)
    }
}

struct SSEStreamTests {
    @Test("jsonEscape escapes control characters")
    func jsonEscapeEscapesControlCharacters() {
        let escaped = SSEStream.jsonEscape("a\n\t\"b\\c")
        #expect(escaped == "a\\n\\t\\\"b\\\\c")
    }

    @Test("buffered writer flushes once for multiple small chunks")
    func bufferedWriterFlushesCombinedChunk() throws {
        let channel = EmbeddedChannel()
        let eventLoop = channel.eventLoop
        let capture = ContextCaptureHandler()
        try channel.pipeline.syncOperations.addHandler(capture)
        guard let context = capture.capturedContext else {
            Issue.record("Expected captured channel context")
            return
        }
        let bound = NIOLoopBound(context, eventLoop: eventLoop)
        var flushed: [ByteBuffer] = []

        let writer = SSEStream.BufferedWriter(
            context: bound,
            eventLoop: eventLoop,
            flushThresholdBytes: 1024,
            emitBody: { flushed.append($0) }
        )
        writer.writeChunk("{\"n\":1}")
        writer.writeChunk("{\"n\":2}")
        writer.flush()

        guard let buffer = flushed.first else {
            Issue.record("Expected flushed buffered body")
            return
        }
        #expect(flushed.count == 1)
        let text = String(buffer: buffer)
        #expect(text.contains("data: {\"n\":1}\n\n"))
        #expect(text.contains("data: {\"n\":2}\n\n"))
    }

    @Test("buffered writer default params flush each small chunk immediately")
    func bufferedWriterDefaultFlushesEachChunk() {
        final class Collector: @unchecked Sendable {
            var texts: [String] = []
            func add(_ buf: ByteBuffer) {
                texts.append(String(buffer: buf))
            }
        }
        let collector = Collector()
        let writer = SSEStream.BufferedWriter(emitBody: { buf in collector.add(buf) })
        writer.writeChunk("{\"a\":1}")
        #expect(collector.texts.count == 1)
        writer.writeChunk("{\"b\":2}")
        #expect(collector.texts.count == 2)
        let joined = collector.texts.joined()
        #expect(joined.contains("data: {\"a\":1}\n\n"))
        #expect(joined.contains("data: {\"b\":2}\n\n"))
    }

    @Test("writeComment formats SSE comment line correctly")
    func writeCommentFormat() async throws {
        let collector = ByteCollector()
        let writer = SSEStream.BufferedWriter(
            flushThresholdBytes: 1,
            emitBody: { buf in Task { await collector.add(buf) } }
        )
        writer.writeComment("keep-alive")
        try await Task.sleep(nanoseconds: 10_000_000)
        let text = await collector.joined()
        #expect(text == ": keep-alive\n\n")
    }

    @Test("writeChunk<T> returns true and writes chunk for encodable value")
    func writeChunkEncodableSuccess() throws {
        let channel = EmbeddedChannel()
        let eventLoop = channel.eventLoop
        let capture = ContextCaptureHandler()
        try channel.pipeline.syncOperations.addHandler(capture)
        guard let context = capture.capturedContext else {
            Issue.record("Expected captured channel context")
            return
        }
        let bound = NIOLoopBound(context, eventLoop: eventLoop)
        let result = SSEStream.writeChunk(
            EncodableValue(value: 42),
            context: bound,
            eventLoop: eventLoop
        )
        #expect(result == true)
    }

    @Test("writeChunk<T> returns false and writes nothing for unencodable value")
    func writeChunkEncodableFailure() throws {
        let channel = EmbeddedChannel()
        let eventLoop = channel.eventLoop
        let capture = ContextCaptureHandler()
        try channel.pipeline.syncOperations.addHandler(capture)
        guard let context = capture.capturedContext else {
            Issue.record("Expected captured channel context")
            return
        }
        let bound = NIOLoopBound(context, eventLoop: eventLoop)
        let result = SSEStream.writeChunk(
            FailingEncodable(),
            context: bound,
            eventLoop: eventLoop
        )
        #expect(result == false)
    }

    @Test("writeHeaders is a no-op when the channel is inactive")
    func writeHeadersSkipsInactiveChannel() async throws {
        let channel = EmbeddedChannel()
        let eventLoop = channel.eventLoop
        let recorder = OutboundRecorder()
        try channel.pipeline.syncOperations.addHandler(recorder, position: .first)
        let capture = ContextCaptureHandler()
        try channel.pipeline.syncOperations.addHandler(capture)
        guard let context = capture.capturedContext else {
            Issue.record("Expected captured channel context")
            return
        }
        let bound = NIOLoopBound(context, eventLoop: eventLoop)

        try await channel.close().get()
        SSEStream.writeHeaders(context: bound, eventLoop: eventLoop, corsHeaders: [])
        (eventLoop as? EmbeddedEventLoop)?.run()

        #expect(recorder.parts.isEmpty, "Expected no writes on closed channel, got: \(recorder.parts)")
    }

    @Test("writeChunk is a no-op when the channel is inactive")
    func writeChunkSkipsInactiveChannel() async throws {
        let channel = EmbeddedChannel()
        let eventLoop = channel.eventLoop
        let recorder = OutboundRecorder()
        try channel.pipeline.syncOperations.addHandler(recorder, position: .first)
        let capture = ContextCaptureHandler()
        try channel.pipeline.syncOperations.addHandler(capture)
        guard let context = capture.capturedContext else {
            Issue.record("Expected captured channel context")
            return
        }
        let bound = NIOLoopBound(context, eventLoop: eventLoop)

        try await channel.close().get()
        SSEStream.writeChunk("{\"x\":1}", context: bound, eventLoop: eventLoop)
        (eventLoop as? EmbeddedEventLoop)?.run()

        #expect(recorder.parts.isEmpty, "Expected no writes on closed channel, got: \(recorder.parts)")
    }

    @Test("writeDone is a no-op when the channel is inactive")
    func writeDoneSkipsInactiveChannel() async throws {
        let channel = EmbeddedChannel()
        let eventLoop = channel.eventLoop
        let recorder = OutboundRecorder()
        try channel.pipeline.syncOperations.addHandler(recorder, position: .first)
        let capture = ContextCaptureHandler()
        try channel.pipeline.syncOperations.addHandler(capture)
        guard let context = capture.capturedContext else {
            Issue.record("Expected captured channel context")
            return
        }
        let bound = NIOLoopBound(context, eventLoop: eventLoop)

        try await channel.close().get()
        SSEStream.writeDone(context: bound, eventLoop: eventLoop)
        (eventLoop as? EmbeddedEventLoop)?.run()

        #expect(recorder.parts.isEmpty, "Expected no writes on closed channel, got: \(recorder.parts)")
    }

    @Test("writeComment is a no-op when the channel is inactive")
    func writeCommentSkipsInactiveChannel() async throws {
        let channel = EmbeddedChannel()
        let eventLoop = channel.eventLoop
        let recorder = OutboundRecorder()
        try channel.pipeline.syncOperations.addHandler(recorder, position: .first)
        let capture = ContextCaptureHandler()
        try channel.pipeline.syncOperations.addHandler(capture)
        guard let context = capture.capturedContext else {
            Issue.record("Expected captured channel context")
            return
        }
        let bound = NIOLoopBound(context, eventLoop: eventLoop)

        try await channel.close().get()
        SSEStream.writeComment("keep-alive", context: bound, eventLoop: eventLoop)
        (eventLoop as? EmbeddedEventLoop)?.run()

        #expect(recorder.parts.isEmpty, "Expected no writes on closed channel, got: \(recorder.parts)")
    }

    @Test("writeChunk<T> false return stops a guarded stream loop after N chunks")
    func writeChunkGuardBreaksLoopOnFailure() throws {
        let channel = EmbeddedChannel()
        let eventLoop = channel.eventLoop
        let capture = ContextCaptureHandler()
        try channel.pipeline.syncOperations.addHandler(capture)
        guard let context = capture.capturedContext else {
            Issue.record("Expected captured channel context")
            return
        }
        let bound = NIOLoopBound(context, eventLoop: eventLoop)

        struct ConditionallyFailingEncodable: Encodable {
            let shouldFail: Bool
            func encode(to encoder: Encoder) throws {
                if shouldFail {
                    throw EncodingError.invalidValue(
                        0,
                        EncodingError.Context(codingPath: [], debugDescription: "intentional failure")
                    )
                }
                var container = encoder.singleValueContainer()
                try container.encode(42)
            }
        }

        let items: [ConditionallyFailingEncodable] = [
            .init(shouldFail: false),
            .init(shouldFail: false),
            .init(shouldFail: true),
            .init(shouldFail: false)
        ]

        var processedCount = 0
        for item in items {
            guard SSEStream.writeChunk(item, context: bound, eventLoop: eventLoop) else { break }
            processedCount += 1
        }

        #expect(processedCount == 2)
    }

    @Test("buffered writer serializes concurrent comments, chunks, flushes, and done")
    func bufferedWriterConcurrentOperations() async throws {
        let channel = try await NIOAsyncTestingChannel { channel in
            try channel.pipeline.syncOperations.addHandler(ContextCaptureHandler(), name: "capture")
        }
        try await channel.connect(to: SocketAddress(ipAddress: "127.0.0.1", port: 0)).get()
        let loop = channel.testingEventLoop
        let bound = try await loop.submit {
            try NIOLoopBound(channel.pipeline.syncOperations.context(name: "capture"), eventLoop: loop)
        }.get()
        let writer = SSEStream.BufferedWriter(context: bound, eventLoop: loop, flushThresholdBytes: 64)

        await withTaskGroup(of: Void.self) { group in
            for idx in 0 ..< 25 {
                group.addTask { writer.writeChunk(#"{"i":\#(idx)}"#) }
                group.addTask { writer.writeComment("keep-alive-\(idx)") }
                group.addTask { writer.flush() }
            }
        }
        writer.writeDone()
        writer.writeComment("late-comment")
        writer.writeChunk(#"{"late":true}"#)
        await loop.run()

        var body = ""
        var sawEnd = false
        while let part = try await channel.readOutbound(as: HTTPServerResponsePart.self) {
            #expect(!sawEnd, "No response part may follow HTTPServerResponsePart.end")
            switch part {
            case let .body(.byteBuffer(buffer)):
                body += String(buffer: buffer)
            case .end:
                sawEnd = true
            default:
                Issue.record("Unexpected response part: \(part)")
            }
        }

        #expect(sawEnd)
        #expect(body.hasSuffix("data: [DONE]\n\n"))
        #expect(!body.contains("late-comment"))
        #expect(!body.contains("late"))
        for idx in 0 ..< 25 {
            #expect(body.contains("data: {\"i\":\(idx)}\n\n"))
            #expect(body.contains(": keep-alive-\(idx)\n\n"))
        }
        _ = try await channel.finish(acceptAlreadyClosed: true)
    }
}

private actor ByteCollector {
    private var buffers: [ByteBuffer] = []
    func add(_ buf: ByteBuffer) {
        buffers.append(buf)
    }

    func joined() -> String {
        buffers.compactMap { String(buffer: $0) }.joined()
    }
}

private struct EncodableValue: Encodable {
    let value: Int
}

private struct FailingEncodable: Encodable {
    func encode(to encoder: Encoder) throws {
        throw EncodingError.invalidValue(
            0,
            EncodingError.Context(codingPath: [], debugDescription: "intentional failure")
        )
    }
}
