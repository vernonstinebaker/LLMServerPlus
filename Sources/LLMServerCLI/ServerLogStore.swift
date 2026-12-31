import Foundation
import LLMServerModels
import os.log

public enum ServerLogStore {
    public static var defaultLogURL: URL {
        URL(fileURLWithPath: ServerConfig.configDirectory)
            .appendingPathComponent("server.log")
    }

    public static let defaultMaxBytes: Int64 = 5_000_000

    public static func rotateIfNeeded(
        logURL: URL = defaultLogURL,
        maxBytes: Int64 = defaultMaxBytes
    ) {
        guard
            let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
            let size = attrs[.size] as? Int64,
            size > maxBytes else { return }

        let rotatedURL = logURL.deletingLastPathComponent()
            .appendingPathComponent("server.log.1")

        try? FileManager.default.removeItem(at: rotatedURL)

        do {
            try FileManager.default.moveItem(at: logURL, to: rotatedURL)
        } catch {
            os_log(
                .error,
                "ServerLogStore: failed to rotate %{public}@: %{public}@",
                logURL.path,
                error.localizedDescription
            )
        }
    }

    public static func recentLines(
        logURL: URL = defaultLogURL,
        maxLines: Int = 200
    ) -> [String] {
        guard
            let data = try? Data(contentsOf: logURL),
            let text = String(data: data, encoding: .utf8) else { return [] }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        return Array(lines.suffix(maxLines)).map(String.init)
    }
}
