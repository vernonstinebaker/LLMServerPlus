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

        return await Self.serve(request, on: server, transport: transport)
    }

    static func serve(
        _ request: HTTPRequest,
        on server: Server,
        transport: StatelessHTTPServerTransport
    ) async -> HTTPResponse {
        let response = await withTaskCancellationHandler(operation: {
            await transport.handleRequest(request)
        }, onCancel: {
            Task {
                await server.stop()
            }
        })

        guard case let .stream(source) = response.body else {
            await server.stop()
            return response
        }

        var streamed = response
        streamed.body = .stream(relay(source, stopping: server))
        return streamed
    }

    private static func relay(
        _ source: AsyncThrowingStream<Data, Swift.Error>,
        stopping server: Server
    ) -> AsyncThrowingStream<Data, Swift.Error> {
        let (stream, continuation) = AsyncThrowingStream<Data, Swift.Error>.makeStream(
            bufferingPolicy: .bufferingNewest(1024)
        )
        let forwardingTask = Task {
            do {
                for try await data in source {
                    if case .terminated = continuation.yield(data) {
                        return
                    }
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in
            forwardingTask.cancel()
            Task {
                await server.stop()
            }
        }
        return stream
    }

    static func makeTransport(allowedHosts: [String]) -> StatelessHTTPServerTransport {
        let originValidator: OriginValidator = if allowedHosts == ["*"] {
            .disabled
        } else {
            OriginValidator(allowedHosts: allowedHosts, allowedOrigins: origins(for: allowedHosts))
        }

        return StatelessHTTPServerTransport(validators: [
            originValidator,
            AcceptHeaderValidator(mode: .requiresJSON),
            ContentTypeValidator(),
            ProtocolVersionValidator()
        ])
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
                    throw MCPServiceError.toolCallTimeout(name)
                }

                guard let firstResult = try await group.next() else {
                    throw MCPServiceError.toolCallTimeout(name)
                }

                group.cancelAll()
                return firstResult
            }
        } catch let error as MCPServiceError {
            resultTask.cancel()
            if case .toolCallTimeout = error {
                try? await client.cancelRequest(requestContext.id, reason: "Tool call timed out")
            }
            throw error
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

        await server.setHandler(for: ListTools.self) { _, _ in
            await .init(tools: self.currentToolsForMCP())
        }

        await server.setHandler(for: CallTool.self) { params, _ in
            do {
                let arguments = params.arguments.map { MCPValueCodec.valueObjectToJSONValue(.object($0)) }
                let response = try await self.callTool(name: params.name, arguments: arguments)
                return .init(
                    content: response.content.map(MCPValueCodec.toMCPContent),
                    structuredContent: response.structuredContent.map(MCPValueCodec.jsonValueToMCPValue),
                    isError: response.isError,
                    meta: MCPValueCodec.mcpMetadata(from: response.meta)
                )
            } catch {
                return .init(
                    content: [.text(error.localizedDescription, annotations: nil, meta: nil)],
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
                description: tool.description,
                inputSchema: MCPValueCodec.jsonValueToMCPValue(MCPValueCodec.normalizedInputSchema(tool.inputSchema)),
                title: tool.title,
                annotations: MCPValueCodec.mcpToolAnnotations(tool.annotations),
                outputSchema: tool.outputSchema.map(MCPValueCodec.jsonValueToMCPValue),
                icons: tool.icons?.map(MCPValueCodec.mcpIcon),
                meta: MCPValueCodec.mcpMetadata(from: tool.meta)
            )
        }
    }
}
