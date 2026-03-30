import Testing
import Foundation
import LLMServerModels
@testable import ServerCore

@Suite("ModelsHealthHandler Tests")
struct ModelsHealthHandlerTests {

    @Test("returns accessible true when directory exists")
    func accessibleWhenDirectoryExists() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModelsHealthTest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let handler = ModelsHealthHandler(modelsDirectory: dir.path)
        let (status, body) = await handler.handleHealth()
        #expect(status.code == 200)
        #expect(body.contains("true"))
        #expect(body.contains("accessible"))
    }

    @Test("returns accessible false when directory does not exist")
    func notAccessibleWhenMissing() async {
        let handler = ModelsHealthHandler(modelsDirectory: "/nonexistent/path/\(UUID().uuidString)")
        let (status, body) = await handler.handleHealth()
        #expect(status.code == 200)
        #expect(body.contains("false"))
    }

    @Test("returns modelCount 0 when directory is empty")
    func modelCountZeroForEmptyDir() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModelsHealthTest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let handler = ModelsHealthHandler(modelsDirectory: dir.path)
        let (_, body) = await handler.handleHealth()
        guard let data = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            Issue.record("body not valid JSON: \(body)")
            return
        }
        #expect(obj["modelCount"] as? Int == 0)
    }

    @Test("returns modelCount matching subdirectory count")
    func modelCountMatchesSubdirectories() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModelsHealthTest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent("model-a"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent("model-b"), withIntermediateDirectories: true)

        let handler = ModelsHealthHandler(modelsDirectory: dir.path)
        let (_, body) = await handler.handleHealth()
        guard let data = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            Issue.record("body not valid JSON: \(body)")
            return
        }
        #expect(obj["modelCount"] as? Int == 2)
    }

    @Test("response includes directory path")
    func responseIncludesDirectoryPath() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModelsHealthTest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let handler = ModelsHealthHandler(modelsDirectory: dir.path)
        let (_, body) = await handler.handleHealth()
        #expect(body.contains(dir.path))
    }
}
