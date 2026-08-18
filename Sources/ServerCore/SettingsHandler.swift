import Foundation
import LLMServerModels
import NIOHTTP1

struct SettingsHandler {
    private let currentConfig: @Sendable () -> ServerConfig
    private let mutate: @Sendable (ServerConfig) async throws -> ServerConfig
    private let diskLoader: @Sendable () -> ServerConfig?

    init(
        currentConfig: @escaping @Sendable () -> ServerConfig,
        mutate: @escaping @Sendable (ServerConfig) async throws -> ServerConfig,
        diskLoader: (@Sendable () -> ServerConfig?)? = nil
    ) {
        self.currentConfig = currentConfig
        self.mutate = mutate
        self.diskLoader = diskLoader ?? { nil }
    }

    func handleGet() async -> (HTTPResponseStatus, String) {
        let config = currentConfig()
        let dto = SettingsDTO(from: config)
        guard
            let data = try? JSONCoding.encode(dto),
            let json = String(data: data, encoding: .utf8) else
        {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handlePut(body: Data?) async -> (HTTPResponseStatus, String) {
        guard let body else {
            return (.badRequest, #"{"error":"missing body"}"#)
        }
        guard let dto = try? JSONCoding.decode(SettingsDTO.self, from: body) else {
            return (.badRequest, #"{"error":"invalid JSON"}"#)
        }
        let config = mergedConfig(base: dto)
        if let error = validateDiskCache(in: config) {
            return (.badRequest, error)
        }
        guard let result = try? await mutate(config) else {
            return (.internalServerError, #"{"error":"mutation failed"}"#)
        }
        let resultDTO = SettingsDTO(from: result)
        guard
            let data = try? JSONCoding.encode(resultDTO),
            let json = String(data: data, encoding: .utf8) else
        {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handlePatch(body: Data?) async -> (HTTPResponseStatus, String) {
        guard let body else {
            return (.badRequest, #"{"error":"missing body"}"#)
        }
        guard let patch = try? JSONCoding.decode(SettingsPatchDTO.self, from: body) else {
            return (.badRequest, #"{"error":"invalid JSON"}"#)
        }
        let config = mergedConfig(base: patch)
        if let error = validateDiskCache(in: config) {
            return (.badRequest, error)
        }
        guard let result = try? await mutate(config) else {
            return (.internalServerError, #"{"error":"mutation failed"}"#)
        }
        let resultDTO = SettingsDTO(from: result)
        guard
            let data = try? JSONCoding.encode(resultDTO),
            let json = String(data: data, encoding: .utf8) else
        {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    private func mergedConfig(base dto: SettingsDTO) -> ServerConfig {
        let diskConfig = diskLoader() ?? currentConfig()
        return dto.apply(to: diskConfig)
    }

    private func mergedConfig(base patch: SettingsPatchDTO) -> ServerConfig {
        let diskConfig = diskLoader() ?? currentConfig()
        return patch.apply(to: diskConfig)
    }

    private func validateDiskCache(in config: ServerConfig) -> String? {
        do {
            try config.validateDiskCacheConfiguration()
            return nil
        } catch {
            return #"{"error":"invalid disk cache directory"}"#
        }
    }
}
