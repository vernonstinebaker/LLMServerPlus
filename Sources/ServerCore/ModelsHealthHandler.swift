import Foundation
import NIOHTTP1
import LLMServerModels

struct ModelsHealthHandler {
    private let modelsDirectory: String

    init(modelsDirectory: String) {
        self.modelsDirectory = modelsDirectory
    }

    func handleHealth() async -> (HTTPResponseStatus, String) {
        var isDir: ObjCBool = false
        let accessible = FileManager.default.fileExists(atPath: modelsDirectory, isDirectory: &isDir) && isDir.boolValue

        let modelCount: Int
        if accessible,
           let contents = try? FileManager.default.contentsOfDirectory(atPath: modelsDirectory) {
            modelCount = contents.filter { item in
                var itemIsDir: ObjCBool = false
                let full = (modelsDirectory as NSString).appendingPathComponent(item)
                return FileManager.default.fileExists(atPath: full, isDirectory: &itemIsDir) && itemIsDir.boolValue
            }.count
        } else {
            modelCount = 0
        }

        let response = ModelsHealthResponse(
            accessible: accessible,
            directory: modelsDirectory,
            modelCount: modelCount
        )
        guard let data = try? JSONCoding.encode(response),
              let json = String(data: data, encoding: .utf8) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }
}

struct ModelsHealthResponse: Codable, Sendable {
    let accessible: Bool
    let directory: String
    let modelCount: Int
}
