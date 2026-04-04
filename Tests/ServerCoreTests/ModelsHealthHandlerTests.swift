import Foundation
import LLMServerModels
@testable import ServerCore
import Testing

struct ModelsHealthHandlerTests {
    @Test("returns accessible true when directory exists")
    func accessibleWhenDirectoryExists() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModelsHealthTest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let handler = ModelsHandler(localLister: { [] }, remoteLister: { [] }, modelsDirectory: dir.path)
        let (status, body) = await handler.handleHealth()
        #expect(status.code == 200)
        #expect(body.contains("true"))
        #expect(body.contains("accessible"))
    }

    @Test("returns accessible false when directory does not exist")
    func notAccessibleWhenMissing() async {
        let handler = ModelsHandler(
            localLister: { [] },
            remoteLister: { [] },
            modelsDirectory: "/nonexistent/path/\(UUID().uuidString)"
        )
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

        let handler = ModelsHandler(localLister: { [] }, remoteLister: { [] }, modelsDirectory: dir.path)
        let (_, body) = await handler.handleHealth()
        guard
            let data = body.data(using: .utf8),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else
        {
            Issue.record("body not valid JSON: \(body)")
            return
        }
        #expect(obj["modelCount"] as? Int == 0)
    }

    @Test("returns modelCount matching validated model count from lister")
    func modelCountMatchesValidatedModels() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModelsHealthTest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let model1 = ModelInfo(
            id: "model-a",
            name: "Model A",
            path: dir.appendingPathComponent("model-a").path,
            sizeBytes: 0
        )
        let model2 = ModelInfo(
            id: "model-b",
            name: "Model B",
            path: dir.appendingPathComponent("model-b").path,
            sizeBytes: 0
        )
        let handler = ModelsHandler(localLister: { [model1, model2] }, remoteLister: { [] }, modelsDirectory: dir.path)
        let (_, body) = await handler.handleHealth()
        guard
            let data = body.data(using: .utf8),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else
        {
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

        let handler = ModelsHandler(localLister: { [] }, remoteLister: { [] }, modelsDirectory: dir.path)
        let (_, body) = await handler.handleHealth()
        #expect(body.contains(dir.path))
    }
}
