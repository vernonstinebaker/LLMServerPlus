import Foundation
import LLMServerModels
import NIOHTTP1

struct SettingsHandler {
    private let currentConfig: @Sendable () -> ServerConfig
    private let mutate: @Sendable (ServerConfig) async throws -> ServerConfig

    init(
        currentConfig: @escaping @Sendable () -> ServerConfig,
        mutate: @escaping @Sendable (ServerConfig) async throws -> ServerConfig
    ) {
        self.currentConfig = currentConfig
        self.mutate = mutate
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
        let config = currentConfig()
        let updated = dto.apply(to: config)
        guard let result = try? await mutate(updated) else {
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
        let config = currentConfig()
        let updated = patch.apply(to: config)
        guard let result = try? await mutate(updated) else {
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
}
