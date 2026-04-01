import XCTest
@testable import LLMServerModels

final class JSONCodingTests: XCTestCase {
    struct TestData: Codable, Equatable {
        let id: Int
        let name: String
        let url: String
    }

    func testThreadLocalJSONEncoderPooling() async throws {
        // TDD Test: Ensure JSONCoding handles high concurrency without caching dirty states or crashing
        // The implementation should pool Encoders and Decoders using a thread safe mechanism
        
        let testObjects = (0..<1000).map { i in
            TestData(id: i, name: "Item \(i)", url: "https://example.com/\(i)")
        }
        
        // Spawn 100 concurrent tasks decoding and encoding
        await withTaskGroup(of: Void.self) { group in
            for object in testObjects {
                group.addTask {
                    do {
                        let encoded = try JSONCoding.encode(object)
                        let encodedString = String(data: encoded, encoding: .utf8)!
                        
                        // Enforce `.withoutEscapingSlashes` is maintained
                        XCTAssertTrue(encodedString.contains("https://example.com/"))
                        XCTAssertFalse(encodedString.contains("https:\\/\\/example.com\\/"))
                        
                        let decoded = try JSONCoding.decode(TestData.self, from: encoded)
                        XCTAssertEqual(decoded, object)
                    } catch {
                        XCTFail("JSONCoding failed under concurrency: \(error)")
                    }
                }
            }
        }
    }
}
