import Foundation
import LLMServerModels

public struct ModelDiscovery {
    private let fm: FileManager

    public init(fileManager: FileManager = .default) {
        self.fm = fileManager
    }

    public func scanModels(at rootPath: String) -> [ModelInfo] {
        let expandedPath = (rootPath as NSString).expandingTildeInPath
        guard fm.fileExists(atPath: expandedPath) else { return [] }

        var models: [ModelInfo] = []
        let rootURL = URL(fileURLWithPath: expandedPath)

        guard let orgDirs = try? fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        for orgDir in orgDirs {
            guard let repoDirs = try? fm.contentsOfDirectory(
                at: orgDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for repoDir in repoDirs {
                if isValidModel(at: repoDir.path) {
                    let orgName = orgDir.lastPathComponent
                    let repoName = repoDir.lastPathComponent
                    let id = "\(orgName)/\(repoName)"
                    let size = directorySize(at: repoDir.path)

                    models.append(ModelInfo(
                        id: id,
                        name: repoName,
                        path: repoDir.path,
                        sizeBytes: size,
                        format: .safetensors
                    ))
                }
            }
        }

        return models.sorted { $0.id < $1.id }
    }

    public func isValidModel(at path: String) -> Bool {
        let dirURL = URL(fileURLWithPath: path)

        guard fm.fileExists(atPath: dirURL.appendingPathComponent("config.json").path) else {
            return false
        }

        let tokenizerNames = ["tokenizer.json", "tokenizer.model", "spiece.model"]
        let hasTokenizer = tokenizerNames.contains { name in
            fm.fileExists(atPath: dirURL.appendingPathComponent(name).path)
        }
        guard hasTokenizer else { return false }

        guard let contents = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return false }

        return contents.contains { $0.pathExtension == "safetensors" }
    }

    private func directorySize(at path: String) -> Int64 {
        guard let enumerator = fm.enumerator(atPath: path) else { return 0 }
        var size: Int64 = 0
        while let file = enumerator.nextObject() as? String {
            let fullPath = (path as NSString).appendingPathComponent(file)
            if let attrs = try? fm.attributesOfItem(atPath: fullPath),
               let fileSize = attrs[.size] as? Int64 {
                size += fileSize
            }
        }
        return size
    }
}
