import NIOHTTP1
@testable import ServerCore
import Testing

struct HTTPConnectionPolicyTests {
    @Test("HTTP/1.1 defaults to keep-alive")
    func http11DefaultsToKeepAlive() {
        #expect(!HTTPConnectionPolicy.shouldClose(version: .http1_1, requestConnectionHeader: nil))
    }

    @Test("HTTP/1.1 Connection close forces close")
    func http11ConnectionClose() {
        #expect(HTTPConnectionPolicy.shouldClose(version: .http1_1, requestConnectionHeader: "close"))
        #expect(HTTPConnectionPolicy.shouldClose(version: .http1_1, requestConnectionHeader: "Close, TE"))
    }

    @Test("HTTP/1.0 defaults to close")
    func http10DefaultsToClose() {
        #expect(HTTPConnectionPolicy.shouldClose(version: .http1_0, requestConnectionHeader: nil))
    }

    @Test("HTTP/1.0 Connection keep-alive stays open")
    func http10KeepAlive() {
        #expect(!HTTPConnectionPolicy.shouldClose(version: .http1_0, requestConnectionHeader: "keep-alive"))
    }

    @Test("forceClose wins over keep-alive")
    func forceCloseWins() {
        #expect(
            HTTPConnectionPolicy.shouldClose(
                version: .http1_1,
                requestConnectionHeader: "keep-alive",
                forceClose: true
            )
        )
    }
}
