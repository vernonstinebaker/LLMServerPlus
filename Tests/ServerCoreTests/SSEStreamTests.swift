import Testing
@testable import ServerCore

@Suite("SSEStream Tests")
struct SSEStreamTests {
    @Test("jsonEscape escapes control characters")
    func jsonEscapeEscapesControlCharacters() {
        let escaped = SSEStream.jsonEscape("a\n\t\"b\\c")
        #expect(escaped == "a\\n\\t\\\"b\\\\c")
    }
}
