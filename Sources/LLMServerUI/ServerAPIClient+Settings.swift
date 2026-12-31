import Foundation
import LLMServerModels

public extension ServerAPIClient {
    static func mutateRemoteConfig(
        _ config: ServerConfig,
        target: ServerConfig,
        session: URLSession = .shared
    ) async throws -> ServerConfig {
        var result = try await sendSettingsMutation(
            method: "PUT",
            body: JSONCoding.encode(SettingsDTO(from: config)),
            target: target,
            applyingTo: config,
            session: session
        )
        guard config.authToken != target.authToken else {
            return result
        }
        var patch = SettingsPatchDTO()
        patch.authToken = .some(config.authToken ?? "")
        result = try await sendSettingsMutation(
            method: "PATCH",
            body: JSONCoding.encode(patch),
            target: target,
            applyingTo: result,
            session: session
        )
        return result
    }

    private static func sendSettingsMutation(
        method: String,
        body: Data,
        target: ServerConfig,
        applyingTo base: ServerConfig,
        session: URLSession
    ) async throws -> ServerConfig {
        guard let url = target.localURL(path: "/settings") else {
            throw URLError(.badURL)
        }
        var request = target.authorizedRequest(url: url, method: method, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        if let dto = try? JSONCoding.decode(SettingsDTO.self, from: data) {
            return dto.apply(to: base)
        }
        return base
    }
}
