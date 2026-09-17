import Foundation
import LLMServerModels
import Testing

struct RequestLogEntryTests {
    @Test("client identity fields round-trip through JSON")
    func identityFieldsRoundTrip() throws {
        let entry = RequestLogEntry(
            method: "POST",
            path: "/v1/chat/completions",
            statusCode: 200,
            durationMs: 123.5,
            model: "test-model",
            promptTokens: 10,
            completionTokens: 5,
            peerAddress: "127.0.0.1:54321",
            userAgent: "LLMChat/1.0",
            bodyBytes: 204_800,
            stream: true,
            rejectedToolCalls: 2,
            recoveredToolCalls: 1
        )

        let data = try JSONEncoder().encode(entry)
        let decoded = try JSONDecoder().decode(RequestLogEntry.self, from: data)

        #expect(decoded.peerAddress == "127.0.0.1:54321")
        #expect(decoded.userAgent == "LLMChat/1.0")
        #expect(decoded.bodyBytes == 204_800)
        #expect(decoded.stream == true)
        #expect(decoded.rejectedToolCalls == 2)
        #expect(decoded.recoveredToolCalls == 1)
    }

    @Test("entries written before the identity fields decode with nils")
    func legacyEntryDecodesWithNilIdentity() throws {
        let json = """
        {"id":"e1","timestamp":0,"method":"POST","path":"/v1/chat/completions",
         "statusCode":200,"durationMs":1.0}
        """
        let decoded = try JSONDecoder().decode(RequestLogEntry.self, from: Data(json.utf8))

        #expect(decoded.peerAddress == nil)
        #expect(decoded.userAgent == nil)
        #expect(decoded.bodyBytes == nil)
        #expect(decoded.stream == nil)
        #expect(decoded.rejectedToolCalls == nil)
        #expect(decoded.recoveredToolCalls == nil)
    }
}
