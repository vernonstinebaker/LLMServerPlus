import Foundation
import LLMServerModels

public enum MCPBridgeCommand {
    public enum BridgeError: Error {
        case invalidMCPEndpoint
    }

    public static func run(config: ServerConfig) async throws {
        guard let endpoint = config.localURL(path: "/mcp") else {
            throw BridgeError.invalidMCPEndpoint
        }
        let session = URLSession(configuration: .ephemeral)

        while let line = readLine(strippingNewline: true) {
            guard !line.isEmpty else { continue }
            guard let data = line.data(using: .utf8) else { continue }

            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.httpBody = data

            do {
                let (responseData, response) = try await session.data(for: request)
                if
                    let httpResponse = response as? HTTPURLResponse,
                    httpResponse.statusCode == 200 || httpResponse.statusCode == 202
                {
                    if let stringResult = String(data: responseData, encoding: .utf8), !stringResult.isEmpty {
                        print(stringResult)
                        fflush(stdout)
                    }
                } else if let httpResponse = response as? HTTPURLResponse {
                    // Try to print the error response if it's JSON
                    if let stringResult = String(data: responseData, encoding: .utf8), !stringResult.isEmpty {
                        print(stringResult)
                        fflush(stdout)
                    } else {
                        FileHandle.standardError.write(Data("HTTP Error: \(httpResponse.statusCode)\n".utf8))
                    }
                }
            } catch {
                FileHandle.standardError.write(Data("Bridge execution error: \(error.localizedDescription)\n".utf8))
            }
        }
    }
}
