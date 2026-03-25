import Foundation
@testable import Providers

final class TestHTTPTransport: HTTPTransport, @unchecked Sendable {
    var dataHandler: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    var streamHandler: @Sendable (URLRequest) async throws -> (AsyncThrowingStream<String, Error>, URLResponse)

    init(
        dataHandler: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse),
        streamHandler: @escaping @Sendable (URLRequest) async throws -> (AsyncThrowingStream<String, Error>, URLResponse)
    ) {
        self.dataHandler = dataHandler
        self.streamHandler = streamHandler
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await dataHandler(request)
    }

    func byteStream(for request: URLRequest) async throws -> (AsyncThrowingStream<String, Error>, URLResponse) {
        try await streamHandler(request)
    }
}
