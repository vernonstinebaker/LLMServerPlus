import Foundation
import Testing

struct ToolingConfigTests {
    @Test("SwiftLint does not both disable and opt in force_unwrapping")
    func swiftLintForceUnwrappingIsNotContradictory() throws {
        let yaml = try String(contentsOf: repositoryRoot().appendingPathComponent(".swiftlint.yml"), encoding: .utf8)
        let disabled = ruleNames(in: yaml, section: "disabled_rules:")
        let optIn = ruleNames(in: yaml, section: "opt_in_rules:")
        #expect(
            !(disabled.contains("force_unwrapping") && optIn.contains("force_unwrapping")),
            "force_unwrapping cannot be listed under both disabled_rules and opt_in_rules"
        )
        #expect(
            optIn.contains("force_unwrapping") && !disabled.contains("force_unwrapping"),
            "force_unwrapping must be enabled as an opt-in rule"
        )
    }

    @Test("Sources do not force-unwrap URL(string:)")
    func sourcesDoNotForceUnwrapURLString() throws {
        let root = try repositoryRoot().appendingPathComponent("Sources")
        let files = try swiftFiles(under: root)
        let pattern = /URL\(string:[^)]+\)!/
        var hits: [String] = []
        for file in files {
            let contents = try String(contentsOf: file, encoding: .utf8)
            if contents.contains(pattern) {
                hits.append(file.path)
            }
        }
        #expect(hits.isEmpty, "Force-unwrapped URL(string:) in \(hits.joined(separator: ", "))")
    }

    @Test("CI uses a macOS 26 / Xcode 26+ image")
    func ciMatchesPackagePlatform() throws {
        let yaml = try String(
            contentsOf: repositoryRoot().appendingPathComponent(".github/workflows/ci.yml"),
            encoding: .utf8
        )
        #expect(yaml.contains("macos-26") || yaml.contains("xcode-27"))
        #expect(!yaml.contains("macos-15"))
        #expect(!yaml.contains("Xcode_16"))
    }

    @Test("Xcode UI target does not depend on Providers")
    func xcodeUITargetOmitsProviders() throws {
        let project = try String(
            contentsOf: repositoryRoot().appendingPathComponent("LLMServerPlus.xcodeproj/project.xcproj"),
            encoding: .utf8
        )
        let uiMarker = try #require(project.range(of: "\"name\": \"LLMServerPlusUI\""))
        // Top-level target names sit at a fixed indent; the first one after the
        // UI marker ends the UI target block.
        let nextTarget = project.range(
            of: "\n      \"name\": \"",
            range: uiMarker.upperBound ..< project.endIndex
        )
        let uiSection = project[uiMarker.upperBound ..< (nextTarget?.lowerBound ?? project.endIndex)]

        #expect(!uiSection.contains("\"product-name\": \"Providers\""))
        // Control: the CLI target does link Providers, so the probe above is
        // capable of detecting it.
        let cliMarker = try #require(project.range(of: "\"name\": \"llmserverplus\""))
        let cliSection = project[cliMarker.upperBound ..< (nextTarget?.lowerBound ?? project.endIndex)]
        #expect(cliSection.contains("\"product-name\": \"Providers\""))

        #expect(project.contains("\"MACOSX_DEPLOYMENT_TARGET\": \"26.0\""))
        #expect(project.contains("\"SWIFT_VERSION\": \"6.2\""))
        #expect(!project.contains("\"MACOSX_DEPLOYMENT_TARGET\": \"15.0\""))
    }

    @Test("RequestHandler still dispatches settings PUT and PATCH")
    func requestHandlerRetainsSettingsMutations() throws {
        let source = try String(
            contentsOf: repositoryRoot().appendingPathComponent("Sources/ServerCore/RequestHandler.swift"),
            encoding: .utf8
        )
        #expect(source.contains("handlePut(body:"))
        #expect(source.contains("handlePatch(body:"))
    }

    @Test("isolated Periphery build enables an index store")
    func peripheryIsolatedEnablesIndexStore() throws {
        let script = try String(
            contentsOf: repositoryRoot().appendingPathComponent("Scripts/periphery-isolated.sh"),
            encoding: .utf8
        )
        #expect(script.contains("--enable-index-store"))
        #expect(script.contains("-index-store-path"))
    }
}

private func repositoryRoot(from filePath: String = #filePath) throws -> URL {
    var url = URL(fileURLWithPath: filePath)
    for _ in 0 ..< 10 {
        url.deleteLastPathComponent()
        if FileManager.default.fileExists(atPath: url.appendingPathComponent("API.md").path) {
            return url
        }
    }
    struct MissingRoot: Error {}
    throw MissingRoot()
}

private func swiftFiles(under directory: URL) throws -> [URL] {
    let enumerator = FileManager.default.enumerator(
        at: directory,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles]
    )
    var files: [URL] = []
    while let item = enumerator?.nextObject() as? URL {
        if item.pathExtension == "swift" {
            files.append(item)
        }
    }
    return files
}

private func ruleNames(in yaml: String, section: String) -> Set<String> {
    guard let sectionRange = yaml.range(of: section) else { return [] }
    let rest = yaml[sectionRange.upperBound...]
    var names: Set<String> = []
    for line in rest.split(separator: "\n", omittingEmptySubsequences: false) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            continue
        }
        if trimmed.hasSuffix(":"), !trimmed.hasPrefix("-") {
            break
        }
        if trimmed.hasPrefix("- ") {
            names.insert(String(trimmed.dropFirst(2)))
        }
    }
    return names
}
