import Foundation
import LLMServerModels

public struct ModelDiscovery {
    private let fm: FileManager

    public init(fileManager: FileManager = .default) {
        fm = fileManager
    }

    public func scanModels(at rootPath: String) -> [ModelInfo] {
        let rootURL = URL(filePath: rootPath, directoryHint: .isDirectory)
        return scanModels(at: rootURL)
    }

    public func scanModels(at rootURL: URL) -> [ModelInfo] {
        guard fm.fileExists(atPath: rootURL.path) else { return [] }

        var models: [ModelInfo] = []

        guard
            let orgDirs = try? fm.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return [] }

        for orgDir in orgDirs {
            guard
                let repoDirs = try? fm.contentsOfDirectory(
                    at: orgDir,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

            for repoDir in repoDirs where isValidModel(at: repoDir) {
                let orgName = orgDir.lastPathComponent
                let repoName = repoDir.lastPathComponent
                let id = "\(orgName)/\(repoName)"
                let size = directorySize(at: repoDir)

                    models.append(ModelInfo(
                        id: id,
                        name: repoName,
                        path: repoDir.path,
                        sizeBytes: size,
                        format: .safetensors
                    ))
            }
        }

        return models.sorted { $0.id < $1.id }
    }

    public func isValidModel(at path: String) -> Bool {
        isValidModel(at: URL(filePath: path))
    }

    public func isValidModel(at url: URL) -> Bool {
        guard fm.fileExists(atPath: url.appendingPathComponent("config.json").path) else {
            return false
        }

        let tokenizerNames = ["tokenizer.json", "tokenizer.model", "spiece.model"]
        let hasTokenizer = tokenizerNames.contains { name in
            fm.fileExists(atPath: url.appendingPathComponent(name).path)
        }
        guard hasTokenizer else { return false }

        guard
            let contents = try? fm.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { return false }

        return contents.contains { $0.pathExtension == "safetensors" }
    }

    private func directorySize(at url: URL) -> Int64 {
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var size: Int64 = 0
        while let fileURL = enumerator.nextObject() as? URL {
            if let fileSize = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                size += Int64(fileSize)
            }
        }
        return size
    }
}
