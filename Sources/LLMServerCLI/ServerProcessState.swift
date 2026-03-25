import Darwin
import Foundation
import LLMServerModels

public struct ServerProcessState: Codable, Equatable, Sendable {
    public let pid: Int32
    public let host: String
    public let port: Int
    public let modelsDirectory: String
    public let startedAt: Date

    public init(pid: Int32, host: String, port: Int, modelsDirectory: String, startedAt: Date = Date()) {
        self.pid = pid
        self.host = host
        self.port = port
        self.modelsDirectory = modelsDirectory
        self.startedAt = startedAt
    }

    public static var statePath: String {
        ServerConfig.configDirectory + "/server-state.json"
    }

    public static func load(from path: String = statePath) -> Result<ServerProcessState, Error> {
        guard FileManager.default.fileExists(atPath: path),
              let data = FileManager.default.contents(atPath: path) else {
            return .failure(ServerProcessStateError.notFound)
        }

        do {
            return .success(try JSONCoding.decode(ServerProcessState.self, from: data))
        } catch {
            return .failure(error)
        }
    }

    public func save(to path: String = statePath) throws {
        let directory = URL(fileURLWithPath: path).deletingLastPathComponent().path
        if !FileManager.default.fileExists(atPath: directory) {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        }

        let data = try JSONCoding.encode(self)
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    public static func remove(at path: String = statePath) throws {
        guard FileManager.default.fileExists(atPath: path) else { return }
        try FileManager.default.removeItem(atPath: path)
    }

    public static func isProcessRunning(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}

public enum ServerProcessStateError: Error, Sendable {
    case notFound
}
