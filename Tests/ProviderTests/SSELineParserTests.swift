import Testing
import Foundation
@testable import Providers

@Suite("SSELineParser Tests")
struct SSELineParserTests {

    @Test("payload extracts data after 'data: ' prefix")
    func payloadFromValidLine() {
        let line = "data: {\"foo\":\"bar\"}".data(using: .utf8)!
        let payload = SSELineParser.payload(from: line)
        let expected = "{\"foo\":\"bar\"}".data(using: .utf8)!
        #expect(payload == expected)
    }

    @Test("payload returns donePayload for [DONE] line")
    func payloadFromDoneLine() {
        let line = "data: [DONE]".data(using: .utf8)!
        let payload = SSELineParser.payload(from: line)
        #expect(payload == SSELineParser.donePayload)
    }

    @Test("payload returns nil for line without data prefix")
    func payloadNilWithoutDataPrefix() {
        let line = "event: message_start".data(using: .utf8)!
        #expect(SSELineParser.payload(from: line) == nil)
    }

    @Test("payload returns nil for empty data")
    func payloadNilForEmpty() {
        #expect(SSELineParser.payload(from: Data()) == nil)
    }

    @Test("payload returns data for 'data:' without trailing space")
    func payloadFromDataNoSpace() {
        let line = "data:{\"key\":1}".data(using: .utf8)!
        let expected = "{\"key\":1}".data(using: .utf8)!
        #expect(SSELineParser.payload(from: line) == expected)
    }

    @Test("payload returns empty data for 'data: ' with nothing after it")
    func payloadEmptyAfterPrefix() {
        let line = "data: ".data(using: .utf8)!
        let payload = SSELineParser.payload(from: line)
        #expect(payload == Data())
    }

    @Test("donePayload matches literal [DONE]")
    func donePayloadLiteral() {
        let expected = "[DONE]".data(using: .utf8)!
        #expect(SSELineParser.donePayload == expected)
    }
}
