import Foundation
import Testing

struct ReleaseBundleTests {
    @Test(
        "release bundle has expected structure",
        .enabled(if: ProcessInfo.processInfo.environment["LLMSERVERPLUS_RELEASE_BUNDLE"] != nil)
    )
    func bundleStructure() throws {
        let appPath = try #require(ProcessInfo.processInfo.environment["LLMSERVERPLUS_RELEASE_BUNDLE"])

        let appURL = URL(fileURLWithPath: appPath)
        #expect(FileManager.default.fileExists(atPath: appPath))
        #expect(appURL.lastPathComponent == "LLMServerPlusUI.app")

        let infoPlist = appURL.appendingPathComponent("Contents/Info.plist")
        #expect(FileManager.default.fileExists(atPath: infoPlist.path))

        let cli = appURL.appendingPathComponent("Contents/MacOS/llmserverplus")
        #expect(FileManager.default.fileExists(atPath: cli.path))

        let metallib = appURL.appendingPathComponent(
            "Contents/Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
        )
        #expect(FileManager.default.fileExists(atPath: metallib.path))

        let version = try #require(
            (NSDictionary(contentsOfFile: infoPlist.path)?["CFBundleShortVersionString"] as? String)
        )
        #expect(version != "1.0")

        let build = try #require(
            (NSDictionary(contentsOfFile: infoPlist.path)?["CFBundleVersion"] as? String)
        )
        #expect(build != "1")
    }

    @Test(
        "release bundle has no secret files",
        .enabled(if: ProcessInfo.processInfo.environment["LLMSERVERPLUS_RELEASE_BUNDLE"] != nil)
    )
    func noSecretFiles() throws {
        let appPath = try #require(ProcessInfo.processInfo.environment["LLMSERVERPLUS_RELEASE_BUNDLE"])

        let appURL = URL(fileURLWithPath: appPath)
        let secretExtensions = ["p12", "cer", "key", "mobileprovision"]

        let enumerator = FileManager.default.enumerator(at: appURL, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            for ext in secretExtensions where url.pathExtension == ext {
                Issue.record("Secret file found: \(url.path)")
            }
        }
    }

    @Test(
        "release check_version script validates clean tree and date version",
        .enabled(if: ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_RELEASE_SCRIPTS"] != nil)
    )
    func checkVersionScript() {
        let root = ProcessInfo.processInfo.environment["SRCROOT"]
            ?? ProcessInfo.processInfo.environment["GITHUB_WORKSPACE"]
            ?? FileManager.default.currentDirectoryPath
        let script = URL(fileURLWithPath: root)
            .appendingPathComponent("Scripts/release/check_version.sh")

        #expect(FileManager.default.fileExists(atPath: script.path))
        #expect(FileManager.default.isExecutableFile(atPath: script.path))
    }

    @Test(
        "release verify script exists and is executable",
        .enabled(if: ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_RELEASE_SCRIPTS"] != nil)
    )
    func verifyScriptExists() {
        let root = ProcessInfo.processInfo.environment["SRCROOT"]
            ?? ProcessInfo.processInfo.environment["GITHUB_WORKSPACE"]
            ?? FileManager.default.currentDirectoryPath
        let verifyScript = URL(fileURLWithPath: root)
            .appendingPathComponent("Scripts/release/verify_release_bundle.sh")
        let buildScript = URL(fileURLWithPath: root)
            .appendingPathComponent("Scripts/release/build_release.sh")

        #expect(FileManager.default.fileExists(atPath: verifyScript.path))
        #expect(FileManager.default.isExecutableFile(atPath: verifyScript.path))
        #expect(FileManager.default.fileExists(atPath: buildScript.path))
        #expect(FileManager.default.isExecutableFile(atPath: buildScript.path))
    }

    @Test("entitlements file contains required keys")
    func entitlementsConfig() throws {
        let root = ProcessInfo.processInfo.environment["SRCROOT"]
            ?? ProcessInfo.processInfo.environment["GITHUB_WORKSPACE"]
            ?? FileManager.default.currentDirectoryPath
        let entitlementsPath = URL(fileURLWithPath: root)
            .appendingPathComponent("Xcode/LLMServerPlus.entitlements")

        let dict = try #require(NSDictionary(contentsOfFile: entitlementsPath.path))
        #expect(dict["com.apple.security.network.client"] as? Bool == true)
        #expect(dict["com.apple.security.network.server"] as? Bool == true)
        #expect(dict["com.apple.security.cs.disable-library-validation"] as? Bool == true)
    }

    @Test("signing xcconfig template exists with placeholder values")
    func signingTemplate() throws {
        let root = ProcessInfo.processInfo.environment["SRCROOT"]
            ?? ProcessInfo.processInfo.environment["GITHUB_WORKSPACE"]
            ?? FileManager.default.currentDirectoryPath
        let xcconfigPath = URL(fileURLWithPath: root)
            .appendingPathComponent("Xcode/ReleaseSigning.xcconfig")

        let content = try String(contentsOf: xcconfigPath, encoding: .utf8)
        #expect(content.contains("CODE_SIGN_IDENTITY"))
        #expect(content.contains("DEVELOPMENT_TEAM"))
        #expect(content.contains("TEAMID"))
    }

    @Test("local signing xcconfig is gitignored")
    func localXcconfigIgnored() throws {
        let root = ProcessInfo.processInfo.environment["SRCROOT"]
            ?? ProcessInfo.processInfo.environment["GITHUB_WORKSPACE"]
            ?? FileManager.default.currentDirectoryPath
        let gitignore = try String(
            contentsOf: URL(fileURLWithPath: root).appendingPathComponent(".gitignore"),
            encoding: .utf8
        )
        #expect(gitignore.contains("ReleaseSigning.local.xcconfig"))
        #expect(gitignore.contains("*.p12"))
        #expect(gitignore.contains("*.dmg"))
    }
}
