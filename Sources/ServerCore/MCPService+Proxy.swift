import Foundation
import LLMServerModels
import MCP

extension MCPServiceManager {
    public func handleProxyRequest(
        method: String,
        path: String,
        headers: [String: String],
        body: Data?
    ) async -> HTTPResponse? {
        var normalizedHeaders = headers
        let acceptKey = normalizedHeaders.keys.first { $0.caseInsensitiveCompare("accept") == .orderedSame }
        let offered = acceptKey.flatMap { normalizedHeaders[$0] } ?? ""
        if !offered.lowercased().contains("application/json") {
            normalizedHeaders["Accept"] = "application/json"
        }
        let request = HTTPRequest(method: method, headers: normalizedHeaders, body: body, path: path)
        let transport = Self.makeTransport(allowedHosts: mcpAllowedHosts)
        let server = await makeProxyServer()

        do {
            try await server.start(transport: transport)
        } catch {
            return nil
        }

        return await withTaskCancellationHandler(operation: {
            let response = await transport.handleRequest(request)
            await server.stop()
            return response
        }, onCancel: {
            Task {
                await server.stop()
            }
        })
    }

    static func makeTransport(allowedHosts: [String]) -> StatelessHTTPServerTransport {
        let originValidator: OriginValidator = if allowedHosts == ["*"] {
            .disabled
        } else {
            OriginValidator(allowedHosts: allowedHosts, allowedOrigins: origins(for: allowedHosts))
        }

        let pipeline = StandardValidationPipeline(validators: [
            originValidator,
            AcceptHeaderValidator(mode: .jsonOnly),
            ContentTypeValidator(),
            ProtocolVersionValidator()
        ])
        return StatelessHTTPServerTransport(validationPipeline: pipeline)
    }

    func invokeTool(
        _ name: String,
        arguments: [String: Value]?,
        on client: Client,
        timeout: TimeInterval
    ) async throws -> CallTool.Result {
        let timeoutMilliseconds = max(1, Int64(timeout * 1000))
        let requestContext = try await client.send(CallTool.request(.init(name: name, arguments: arguments)))
        let resultTask = Task {
            try await requestContext.value
        }

        do {
            return try await withThrowingTaskGroup(of: CallTool.Result.self) { group in
                group.addTask {
                    try await resultTask.value
                }

                group.addTask {
                    try await Task.sleep(for: .milliseconds(timeoutMilliseconds))
                    resultTask.cancel()
                    try? await client.cancelRequest(requestContext.requestID, reason: "Tool call timed out")
                    throw MCPServiceError.toolCallTimeout(name)
                }

                guard let firstResult = try await group.next() else {
                    throw MCPServiceError.toolCallTimeout(name)
                }

                group.cancelAll()
                return firstResult
            }
        } catch is CancellationError {
            throw MCPServiceError.toolCallTimeout(name)
        } catch {
            resultTask.cancel()
            throw error
        }
    }

    private func makeProxyServer() async -> Server {
        let server = Server(
            name: "LLMServerPlus MCP Proxy",
            version: "0.1.0",
            capabilities: .init(tools: .init(listChanged: true))
        )

        await server.withMethodHandler(ListTools.self) { _ in
            await .init(tools: self.currentToolsForMCP())
        }

        await server.withMethodHandler(CallTool.self) { params in
            do {
                let arguments = params.arguments.map { MCPValueCodec.valueObjectToJSONValue(.object($0)) }
                let response = try await self.callTool(name: params.name, arguments: arguments)
                return .init(
                    content: response.content.map(MCPValueCodec.toMCPContent),
                    structuredContent: response.structuredContent.map(MCPValueCodec.jsonValueToMCPValue),
                    isError: response.isError,
                    _meta: MCPValueCodec.mcpMetadata(from: response.meta)
                )
            } catch {
                return .init(
                    content: [.text(text: error.localizedDescription, annotations: nil, _meta: nil)],
                    isError: true
                )
            }
        }

        return server
    }

    private static func origins(for hostPatterns: [String]) -> [String] {
        hostPatterns.map { pattern in
            pattern.contains("://") ? pattern : "http://\(pattern)"
        }
    }

    private func currentToolsForMCP() async -> [Tool] {
        toolsByName.values.sorted { $0.prefixedName < $1.prefixedName }.map { tool in
            Tool(
                name: tool.prefixedName,
                title: tool.title,
                description: tool.description,
                inputSchema: MCPValueCodec.jsonValueToMCPValue(MCPValueCodec.normalizedInputSchema(tool.inputSchema)),
                annotations: MCPValueCodec.mcpToolAnnotations(tool.annotations),
                outputSchema: tool.outputSchema.map(MCPValueCodec.jsonValueToMCPValue),
                icons: tool.icons?.map(MCPValueCodec.mcpIcon),
                _meta: MCPValueCodec.mcpMetadata(from: tool.meta)
            )
        }
    }
}
