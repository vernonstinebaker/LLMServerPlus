import Foundation
import LLMServerModels
import Testing

struct LocalModelListingTests {
    private func createTempDir() throws -> String {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("LocalModelListing-\(UUID().uuidString)")
            .path
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    private func createModelDir(root: String, org: String, name: String) throws {
        let modelDir = "\(root)/\(org)/\(name)"
        try FileManager.default.createDirectory(atPath: modelDir, withIntermediateDirectories: true)
        try #"{"model_type":"llama"}"#.write(toFile: "\(modelDir)/config.json", atomically: true, encoding: .utf8)
        try "{}".write(toFile: "\(modelDir)/tokenizer.json", atomically: true, encoding: .utf8)
        try Data([1, 2, 3]).write(to: URL(fileURLWithPath: "\(modelDir)/model.safetensors"))
    }

    @Test("listingEntries returns org/repo model IDs")
    func listingEntriesReturnsOrgRepoIDs() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        try createModelDir(root: tempDir, org: "mlx-community", name: "alpha")
        try createModelDir(root: tempDir, org: "mlx-community", name: "beta")

        let entries = LocalModelListing().listingEntries(at: tempDir)
        #expect(entries.map(\.id) == ["mlx-community/alpha", "mlx-community/beta"])
    }

    @Test("countModels matches listing entry count")
    func countModelsMatchesListing() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        try createModelDir(root: tempDir, org: "org", name: "one")
        try createModelDir(root: tempDir, org: "org", name: "two")

        let listing = LocalModelListing()
        #expect(listing.countModels(at: tempDir) == 2)
        #expect(listing.listingEntries(at: tempDir).count == 2)
    }
}
