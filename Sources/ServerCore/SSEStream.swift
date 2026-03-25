import Foundation
import NIOCore
import NIOHTTP1
import IkigaJSON
import LLMServerModels

public struct SSEStream {
    public static func writeHeaders(context: ChannelHandlerContext, corsHeaders: [(String, String)]) {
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

    public static func writeChunk(_ json: String, context: ChannelHandlerContext) {
        var buffer = context.channel.allocator.buffer(capacity: json.utf8.count + 20)
        buffer.writeString("data: ")
        buffer.writeString(json)
        buffer.writeString("\n\n")
        context.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
        context.flush()
    }

    public static func writeChunk<T: Encodable>(_ value: T, context: ChannelHandlerContext) {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(value),
              let json = String(data: data, encoding: .utf8) else { return }
        writeChunk(json, context: context)
    }

    public static func writeDone(context: ChannelHandlerContext) {
        var buffer = context.channel.allocator.buffer(capacity: 20)
        buffer.writeString("data: [DONE]\n\n")
        context.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
        context.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil as HTTPHeaders?)), promise: nil)
    }

    public static func writeError(_ message: String, context: ChannelHandlerContext) {
        let errorJSON = #"{"error":{"message":"\#(message)","type":"server_error"}}"#
        writeChunk(errorJSON, context: context)
    }
}
