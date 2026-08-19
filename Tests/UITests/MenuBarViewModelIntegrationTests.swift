import Foundation
import LLMServerCLI
import LLMServerModels
import LLMServerUI
import Testing

@MainActor
struct ModelScanIntegrationTests {
    @Test("scanModels discovers directories containing config.json")
    func scanModelsFindsValidModels() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("llmtest-scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let modelA = tmp.appendingPathComponent("org").appendingPathComponent("model-a")
        let modelB = tmp.appendingPathComponent("org").appendingPathComponent("model-b")
        let notAModel = tmp.appendingPathComponent("org").appendingPathComponent("not-a-model")
        try TestModelFixture.writeValidModel(at: modelA)
        try TestModelFixture.writeValidModel(at: modelB)
        try FileManager.default.createDirectory(at: notAModel, withIntermediateDirectories: true)

        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 19999, modelsDirectory: tmp.path),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() },
            serverModelsFetcher: { _ in nil }
        )

        viewModel.scanModels()
        try await Task.sleep(for: .milliseconds(200))

        let ids = viewModel.discoveredLocalModels.map(\.name).sorted()
        #expect(ids == ["model-a", "model-b"])
        #expect(!viewModel.discoveredLocalModels.contains { $0.name == "not-a-model" })
    }

    @Test("scanModels returns empty for non-existent directory")
    func scanModelsEmptyForMissingDir() async throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 19999, modelsDirectory: "/tmp/does-not-exist-\(UUID().uuidString)"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        viewModel.scanModels()
        try await Task.sleep(for: .milliseconds(50))

        #expect(viewModel.discoveredLocalModels.isEmpty)
    }

    @Test("saveSettings expands tilde in models directory")
    func saveSettingsExpandsTilde() async throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        viewModel.editableConfig.modelsDirectory = "~/MLXModels"
        try await viewModel.saveSettings()

        let saved = try store.loadConfig()
        #expect(!saved.modelsDirectory.hasPrefix("~"))
        #expect(saved.modelsDirectory.hasSuffix("/MLXModels"))
    }

    @Test("completeOnboarding expands tilde in models directory")
    func onboardingExpandsTilde() async throws {
        let store = InMemoryAppStateStore()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        try await viewModel.completeOnboarding(modelsDirectory: "~/MyModels", port: "5801", expose: false)

        let saved = try store.loadConfig()
        #expect(!saved.modelsDirectory.hasPrefix("~"))
        #expect(saved.modelsDirectory.hasSuffix("/MyModels"))
    }

    @Test("scanModels picks up newly saved config directory")
    func scanModelsUsesExpandedPath() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("llmtest-tilde-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let modelDir = tmp.appendingPathComponent("org").appendingPathComponent("my-model")
        try TestModelFixture.writeValidModel(at: modelDir)

        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 19999, modelsDirectory: tmp.path),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() },
            serverModelsFetcher: { _ in nil }
        )

        viewModel.scanModels()
        try await Task.sleep(for: .milliseconds(200))

        #expect(viewModel.discoveredLocalModels.count == 1)
        #expect(viewModel.discoveredLocalModels.first?.name == "my-model")
    }

    @Test("scanModels discovers nested model directories")
    func scanModelsFindsNestedModels() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("llmtest-nested-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let orgDir = tmp.appendingPathComponent("mlx-community")
        let modelDir = orgDir.appendingPathComponent("llama-3.2-1b")
        try TestModelFixture.writeValidModel(at: modelDir)

        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 19999, modelsDirectory: tmp.path),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() },
            serverModelsFetcher: { _ in nil }
        )

        viewModel.scanModels()
        try await Task.sleep(for: .milliseconds(200))

        #expect(viewModel.discoveredLocalModels.count == 1)
        #expect(viewModel.discoveredLocalModels.first?.id == "mlx-community/llama-3.2-1b")
        #expect(viewModel.discoveredLocalModels.first?.name == "llama-3.2-1b")
    }
}
