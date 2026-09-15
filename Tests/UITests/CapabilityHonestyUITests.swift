import Foundation
import Testing

struct CapabilityHonestyUITests {
    @Test("settings UI does not render distributed executionReady")
    func settingsUIDoesNotRenderExecutionReady() throws {
        let uiRoot = try repositoryRoot().appendingPathComponent("Sources/LLMServerUI")
        let enumerator = FileManager.default.enumerator(
            at: uiRoot,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )
        var hits: [String] = []
        while let item = enumerator?.nextObject() as? URL {
            guard item.pathExtension == "swift" else { continue }
            let contents = try String(contentsOf: item, encoding: .utf8)
            if contents.contains("executionReady") {
                hits.append(item.lastPathComponent)
            }
        }
        #expect(hits.isEmpty, "executionReady leaked into UI: \(hits.joined(separator: ", "))")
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
