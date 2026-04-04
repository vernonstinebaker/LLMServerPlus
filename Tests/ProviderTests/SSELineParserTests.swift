import Foundation
@testable import Providers
import Testing

struct SSELineParserTests {
    @Test("payload extracts data after 'data: ' prefix")
    func payloadFromValidLine() {
        let line = Data("data: {\"foo\":\"bar\"}".utf8)
        let payload = SSELineParser.payload(from: line)
        let expected = Data("{\"foo\":\"bar\"}".utf8)
        #expect(payload == expected)
    }

    @Test("payload returns donePayload for [DONE] line")
    func payloadFromDoneLine() {
        let line = Data("data: [DONE]".utf8)
        let payload = SSELineParser.payload(from: line)
        #expect(payload == SSELineParser.donePayload)
    }

    @Test("payload returns nil for line without data prefix")
    func payloadNilWithoutDataPrefix() {
        let line = Data("event: message_start".utf8)
        #expect(SSELineParser.payload(from: line) == nil)
    }

    @Test("payload returns nil for empty data")
    func payloadNilForEmpty() {
        #expect(SSELineParser.payload(from: Data()) == nil)
    }

    @Test("payload returns data for 'data:' without trailing space")
    func payloadFromDataNoSpace() {
        let line = Data("data:{\"key\":1}".utf8)
        let expected = Data("{\"key\":1}".utf8)
        #expect(SSELineParser.payload(from: line) == expected)
    }

    @Test("payload returns empty data for 'data: ' with nothing after it")
    func payloadEmptyAfterPrefix() {
        let line = Data("data: ".utf8)
        let payload = SSELineParser.payload(from: line)
        #expect(payload == Data())
    }

    @Test("donePayload matches literal [DONE]")
    func donePayloadLiteral() {
        let expected = Data("[DONE]".utf8)
        #expect(SSELineParser.donePayload == expected)
    }
}
