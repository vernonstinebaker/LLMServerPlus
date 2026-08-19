import Foundation

public struct LocalModelListingEntry: Sendable, Equatable {
    public let id: String
    public let name: String
    public let path: String
    public let sizeBytes: Int64

    public init(id: String, name: String, path: String, sizeBytes: Int64) {
        self.id = id
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
    }
}

public struct LocalModelListing {
    private let fm: FileManager

    public init(fileManager: FileManager = .default) {
        fm = fileManager
    }

    public func listingEntries(at rootPath: String) -> [LocalModelListingEntry] {
        listingEntries(at: URL(filePath: rootPath, directoryHint: .isDirectory))
    }

    public func listingEntries(at rootURL: URL) -> [LocalModelListingEntry] {
        guard fm.fileExists(atPath: rootURL.path) else { return [] }

        guard
            let orgDirs = try? fm.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return [] }

        var entries: [LocalModelListingEntry] = []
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
                entries.append(LocalModelListingEntry(
                    id: "\(orgName)/\(repoName)",
                    name: repoName,
                    path: repoDir.path,
                    sizeBytes: directorySize(at: repoDir)
                ))
            }
        }

        return entries.sorted { $0.id < $1.id }
    }

    public func countModels(at rootPath: String) -> Int {
        countModels(at: URL(filePath: rootPath, directoryHint: .isDirectory))
    }

    public func countModels(at rootURL: URL) -> Int {
        guard fm.fileExists(atPath: rootURL.path) else { return 0 }

        guard
            let orgDirs = try? fm.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return 0 }

        var count = 0
        for orgDir in orgDirs {
            guard
                let repoDirs = try? fm.contentsOfDirectory(
                    at: orgDir,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

            for repoDir in repoDirs where isValidModel(at: repoDir) {
                count += 1
            }
        }
        return count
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
        if !hasTokenizer, !isDFlashDrafter(at: url) {
            return false
        }

        guard
            let contents = try? fm.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { return false }

        return contents.contains { $0.pathExtension == "safetensors" }
    }

    private func isDFlashDrafter(at url: URL) -> Bool {
        jsonObject(at: url.appendingPathComponent("config.json"))["dflash_config"] != nil
    }

    private func jsonObject(at url: URL) -> [String: Any] {
        guard
            let data = try? Data(contentsOf: url),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else
        {
            return [:]
        }
        return object
    }

    private func directorySize(at url: URL) -> Int64 {
        guard
            let contents = try? fm.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { return 0 }

        var size: Int64 = 0
        for fileURL in contents where fileURL.pathExtension == "safetensors" {
            let resolvedURL = fileURL.resolvingSymlinksInPath()
            if
                let values = try? resolvedURL.resourceValues(forKeys: [.fileSizeKey]),
                let fileSize = values.fileSize
            {
                size += Int64(fileSize)
            }
        }
        return size
    }
}
