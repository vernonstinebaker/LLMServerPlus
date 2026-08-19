import Foundation
import LLMServerModels
import NIOHTTP1

struct ModelsHandler {
    private let localLister: @Sendable () async -> [ModelInfo]
    private let remoteLister: @Sendable () async -> [ModelInfo]
    private let remoteProviderLister: @Sendable (String) async -> [ModelInfo]
    private let modelsDirectory: String
    private let modelCounter: @Sendable () async -> Int
    private let remoteModelCounter: @Sendable () async -> Int
    private let unloadCachedModels: @Sendable () async throws -> [String]

    init(
        localLister: @escaping @Sendable () async -> [ModelInfo],
        remoteLister: @escaping @Sendable () async -> [ModelInfo],
        modelsDirectory: String,
        remoteProviderLister: @escaping @Sendable (String) async -> [ModelInfo] = { _ in [] },
        modelCounter: (@Sendable () async -> Int)? = nil,
        remoteModelCounter: (@Sendable () async -> Int)? = nil,
        unloadCachedModels: @escaping @Sendable () async throws -> [String] = { [] }
    ) {
        self.localLister = localLister
        self.remoteLister = remoteLister
        self.remoteProviderLister = remoteProviderLister
        self.modelsDirectory = modelsDirectory
        self.modelCounter = modelCounter ?? { await localLister().count }
        self.remoteModelCounter = remoteModelCounter ?? { await remoteLister().count }
        self.unloadCachedModels = unloadCachedModels
    }

    func handleGetLocal() async -> (HTTPResponseStatus, String) {
        let models = await localLister()
        let entries = models.map { model in
            OpenAIModels.ModelEntry(
                id: model.id,
                contextLength: model.contextLength,
                capabilities: model.capabilities
            )
        }
        let response = OpenAIModels.ModelsResponse(data: entries)
        guard let json = try? JSONCoding.encodeString(response) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handleGetRemote() async -> (HTTPResponseStatus, String) {
        let models = await remoteLister()
        let entries = models.map { model in
            OpenAIModels.ModelEntry(
                id: model.id,
                contextLength: model.contextLength,
                capabilities: model.capabilities
            )
        }
        let response = OpenAIModels.ModelsResponse(data: entries)
        guard let json = try? JSONCoding.encodeString(response) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handleHealth() async -> (HTTPResponseStatus, String) {
        await handleLocalHealth()
    }

    func handleLocalHealth() async -> (HTTPResponseStatus, String) {
        var isDir: ObjCBool = false
        let accessible = FileManager.default.fileExists(atPath: modelsDirectory, isDirectory: &isDir) && isDir.boolValue

        let modelCount: Int = if accessible {
            await modelCounter()
        } else {
            0
        }

        let response = LocalModelsHealthResponse(
            accessible: accessible,
            directory: modelsDirectory,
            modelCount: modelCount
        )
        guard let json = try? JSONCoding.encodeString(response) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handleRemoteHealth() async -> (HTTPResponseStatus, String) {
        let modelCount = await remoteModelCounter()
        let response = RemoteModelsHealthResponse(
            modelCount: modelCount
        )
        guard let json = try? JSONCoding.encodeString(response) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handleGetRemoteProvider(name: String) async -> (HTTPResponseStatus, String) {
        let models = await remoteProviderLister(name)
        let entries = models.map { model in
            OpenAIModels.ModelEntry(
                id: model.id,
                contextLength: model.contextLength,
                capabilities: model.capabilities
            )
        }
        let response = OpenAIModels.ModelsResponse(data: entries)
        guard let json = try? JSONCoding.encodeString(response) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handleUnload() async -> (HTTPResponseStatus, String) {
        do {
            let unloaded = try await unloadCachedModels()
            let response = ModelUnloadResponse(unloaded: unloaded)
            guard let json = try? JSONCoding.encodeString(response) else {
                return (.internalServerError, #"{"error":"encoding failed"}"#)
            }
            return (.ok, json)
        } catch ModelUnloadError.inferenceBusy {
            return (
                .conflict,
                #"{"error":{"message":"Cannot unload models while inference is active","type":"inference_busy"}}"#
            )
        } catch {
            return (.internalServerError, #"{"error":"unload failed"}"#)
        }
    }
}
