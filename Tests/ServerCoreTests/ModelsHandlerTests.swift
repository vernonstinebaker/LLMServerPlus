import Testing
import Foundation
import LLMServerModels
@testable import ServerCore

@Suite("ModelsHandler Tests")
struct ModelsHandlerTests {

    private func makeHandler(
        localModels: [ModelInfo] = [],
        remoteModels: [ModelInfo] = [],
        directory: String = "/tmp/models"
    ) -> ModelsHandler {
        ModelsHandler(
            localLister: { localModels },
            remoteLister: { remoteModels },
            modelsDirectory: directory
        )
    }

    // MARK: - handleGetLocal

    @Test("handleGetLocal returns empty list when no local models")
    func getLocalEmpty() async throws {
        let handler = makeHandler()
        let (status, body) = await handler.handleGetLocal()
        #expect(status.code == 200)
        let data = try #require(body.data(using: .utf8))
        let obj = try #require(try? JSONSerialization.jsonObject(with: data) as? [String: Any])
        let items = try #require(obj["data"] as? [[String: Any]])
        #expect(items.isEmpty)
    }

    @Test("handleGetLocal returns only local model IDs")
    func getLocalWithModels() async throws {
        let local = [
            ModelInfo(id: "org/modelA", name: "modelA", path: "/tmp/org/modelA", sizeBytes: 100, format: .safetensors),
            ModelInfo(id: "org/modelB", name: "modelB", path: "/tmp/org/modelB", sizeBytes: 200, format: .safetensors),
        ]
        let remote = [
            ModelInfo(id: "openai/gpt-4", name: "gpt-4", path: "", sizeBytes: 0, format: .safetensors),
        ]
        let handler = makeHandler(localModels: local, remoteModels: remote)
        let (status, body) = await handler.handleGetLocal()
        #expect(status.code == 200)
        let data = try #require(body.data(using: .utf8))
        let obj = try #require(try? JSONSerialization.jsonObject(with: data) as? [String: Any])
        let items = try #require(obj["data"] as? [[String: Any]])
        #expect(items.count == 2)
        let ids = items.compactMap { $0["id"] as? String }
        #expect(ids.contains("org/modelA"))
        #expect(ids.contains("org/modelB"))
        #expect(!ids.contains("openai/gpt-4"))
    }

    // MARK: - handleGetRemote

    @Test("handleGetRemote returns empty list when no remote models")
    func getRemoteEmpty() async throws {
        let handler = makeHandler()
        let (status, body) = await handler.handleGetRemote()
        #expect(status.code == 200)
        let data = try #require(body.data(using: .utf8))
        let obj = try #require(try? JSONSerialization.jsonObject(with: data) as? [String: Any])
        let items = try #require(obj["data"] as? [[String: Any]])
        #expect(items.isEmpty)
    }

    @Test("handleGetRemote returns only remote model IDs")
    func getRemoteWithModels() async throws {
        let local = [
            ModelInfo(id: "org/modelA", name: "modelA", path: "/tmp", sizeBytes: 0, format: .safetensors),
        ]
        let remote = [
            ModelInfo(id: "openai/gpt-4", name: "gpt-4", path: "", sizeBytes: 0, format: .safetensors),
            ModelInfo(id: "openai/gpt-3.5", name: "gpt-3.5", path: "", sizeBytes: 0, format: .safetensors),
        ]
        let handler = makeHandler(localModels: local, remoteModels: remote)
        let (status, body) = await handler.handleGetRemote()
        #expect(status.code == 200)
        let data = try #require(body.data(using: .utf8))
        let obj = try #require(try? JSONSerialization.jsonObject(with: data) as? [String: Any])
        let items = try #require(obj["data"] as? [[String: Any]])
        #expect(items.count == 2)
        let ids = items.compactMap { $0["id"] as? String }
        #expect(ids.contains("openai/gpt-4"))
        #expect(ids.contains("openai/gpt-3.5"))
        #expect(!ids.contains("org/modelA"))
    }

    // MARK: - handleLocalHealth

    @Test("handleLocalHealth returns accessible false for nonexistent directory")
    func localHealthMissingDir() async {
        let handler = makeHandler(directory: "/nonexistent/\(UUID().uuidString)")
        let (status, body) = await handler.handleLocalHealth()
        #expect(status.code == 200)
        #expect(body.contains("false"))
    }

    @Test("handleLocalHealth returns accessible true and correct modelCount")
    func localHealthExistingDir() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModelsHandlerTest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let local = [
            ModelInfo(id: "org/a", name: "a", path: "\(dir.path)/org/a", sizeBytes: 0, format: .safetensors),
            ModelInfo(id: "org/b", name: "b", path: "\(dir.path)/org/b", sizeBytes: 0, format: .safetensors),
        ]
        let handler = makeHandler(localModels: local, directory: dir.path)
        let (status, body) = await handler.handleLocalHealth()
        #expect(status.code == 200)
        let data = try #require(body.data(using: .utf8))
        let obj = try #require(try? JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(obj["accessible"] as? Bool == true)
        #expect(obj["modelCount"] as? Int == 2)
        #expect(obj["directory"] as? String == dir.path)
    }

    // MARK: - handleRemoteHealth

    @Test("handleRemoteHealth returns modelCount zero when no remote models")
    func remoteHealthEmpty() async throws {
        let handler = makeHandler()
        let (status, body) = await handler.handleRemoteHealth()
        #expect(status.code == 200)
        let data = try #require(body.data(using: .utf8))
        let obj = try #require(try? JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(obj["modelCount"] as? Int == 0)
    }

    @Test("handleRemoteHealth returns correct modelCount")
    func remoteHealthWithModels() async throws {
        let remote = [
            ModelInfo(id: "openai/gpt-4", name: "gpt-4", path: "", sizeBytes: 0, format: .safetensors),
            ModelInfo(id: "openai/gpt-3.5", name: "gpt-3.5", path: "", sizeBytes: 0, format: .safetensors),
            ModelInfo(id: "anthropic/claude", name: "claude", path: "", sizeBytes: 0, format: .safetensors),
        ]
        let handler = makeHandler(remoteModels: remote)
        let (status, body) = await handler.handleRemoteHealth()
        #expect(status.code == 200)
        let data = try #require(body.data(using: .utf8))
        let obj = try #require(try? JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(obj["modelCount"] as? Int == 3)
    }
}
