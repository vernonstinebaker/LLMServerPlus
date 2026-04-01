import Foundation

public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
    func byteStream(for request: URLRequest) async throws -> (AsyncThrowingStream<Data, Error>, URLResponse)
}

extension URLSession: HTTPTransport {
    public func byteStream(for request: URLRequest) async throws -> (AsyncThrowingStream<Data, Error>, URLResponse) {
        let (bytes, response) = try await self.bytes(for: request)
        let stream = AsyncThrowingStream<Data, Error> { continuation in
            Task {
                do {
                    // Extract byte chunks as raw data blocks splitting cleanly on SSE newlines (\n)
                    // This fully bypasses intermediate String mapping/allocations
                    var buffer = Data(capacity: 1024)
                    for try await byte in bytes {
                        if byte == 10 { // \n
                            // Check if last byte is \r (13)
                            if buffer.last == 13 {
                                buffer.removeLast()
                            }
                            continuation.yield(buffer)
                            buffer.removeAll(keepingCapacity: true)
                        } else {
                            buffer.append(byte)
                        }
                    }
                    if !buffer.isEmpty {
                        continuation.yield(buffer)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
        return (stream, response)
    }
}
