import Foundation
import LLMServerModels
import Testing

struct DiskCacheConfigurationTests {
    @Test("ServerConfig disables disk cache by default")
    func defaultsDisableDiskCache() {
        let config = ServerConfig(modelsDirectory: "/tmp/models")
        #expect(config.enableDiskCache == false)
        #expect(config.diskCacheDirectory == nil)
        #expect(config.diskCacheMaxGB == 10)
        #expect(config.defaultDiskCacheDirectoryPath.hasSuffix("/disk-cache"))
    }

    @Test("legacy config.json without disk cache fields loads with disk cache disabled")
    func legacyConfigMigration() throws {
        let json = Data(#"{"port":5801,"modelsDirectory":"/tmp/models"}"#.utf8)
        let config = try JSONCoding.decode(ServerConfig.self, from: json)
        #expect(config.enableDiskCache == false)
        #expect(config.diskCacheDirectory == nil)
    }

    @Test("PrefixCachePolicy carries disk cache settings from ServerConfig")
    func policyCarriesDiskCacheSettings() {
        let config = ServerConfig(
            modelsDirectory: "/tmp/models",
            enableDiskCache: true,
            diskCacheDirectory: "/tmp/cache",
            diskCacheMaxGB: 6
        )
        let policy = PrefixCachePolicy(config: config)
        #expect(policy.enableDiskCache == true)
        #expect(policy.diskCacheDirectory == "/tmp/cache")
        #expect(policy.diskCacheMaxGB == 6)
    }

    @Test("disk cache directory rejects path traversal outside config root")
    func rejectsPathTraversal() {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .path
        #expect(
            DiskCacheDirectoryValidator.isContained(
                path: root + "/disk-cache",
                withinRoot: root
            )
        )
        #expect(
            !DiskCacheDirectoryValidator.isContained(
                path: "/etc/passwd",
                withinRoot: root
            )
        )
        #expect(
            !DiskCacheDirectoryValidator.isContained(
                path: root + "/../outside",
                withinRoot: root
            )
        )
    }

    @Test("ServerConfig validateDiskCacheConfiguration rejects escaped paths")
    func validateRejectsEscapedPaths() {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .path
        let config = ServerConfig(
            modelsDirectory: "/tmp/models",
            enableDiskCache: true,
            diskCacheDirectory: root + "/../outside"
        )
        #expect(throws: DiskCacheConfigurationError.self) {
            try config.validateDiskCacheConfiguration(configRoot: root)
        }
    }

    @Test("SettingsPatchDTO round-trips disk cache fields")
    func settingsPatchRoundTrip() {
        var patch = SettingsPatchDTO()
        patch.enableDiskCache = true
        patch.diskCacheDirectory = "~/.llmserverplus/disk-cache"
        patch.diskCacheMaxGB = 6
        let applied = patch.apply(to: ServerConfig(modelsDirectory: "/tmp/models"))
        #expect(applied.enableDiskCache == true)
        #expect(applied.diskCacheDirectory == "~/.llmserverplus/disk-cache")
        #expect(applied.diskCacheMaxGB == 6)
    }
}
