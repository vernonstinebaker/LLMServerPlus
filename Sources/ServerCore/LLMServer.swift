import Foundation
import Inference
import NIOCore
import NIOHTTP1
import NIOPosix
import LLMServerModels

public actor LLMServer {
    private var group: MultiThreadedEventLoopGroup?
    private var channel: Channel?

    public let port: Int
    public let modelService: any ModelService
    public let mcpService: (any MCPService)?
    public let config: ServerConfig

    public init(config: ServerConfig, modelService: any ModelService, mcpService: (any MCPService)? = nil) {
        self.config = config
        self.port = config.port
        self.modelService = modelService
        self.mcpService = mcpService
    }

    public func start() async throws -> Int {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: System.coreCount)
        self.group = group

        let bootstrap = ServerBootstrap(group: group)
            .serverChannelOption(ChannelOptions.backlog, value: 256)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { [modelService, config, mcpService] channel in
                channel.pipeline.configureHTTPServerPipeline().flatMap {
                    channel.pipeline.addHandler(
                        RequestHandler(
                            modelService: modelService,
                            config: config,
                            eventLoop: channel.eventLoop,
                            mcpService: mcpService
                        )
                    )
                }
            }
            .childChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(ChannelOptions.socketOption(.tcp_nodelay), value: 1)
            .childChannelOption(ChannelOptions.maxMessagesPerRead, value: 16)
            .childChannelOption(ChannelOptions.recvAllocator, value: AdaptiveRecvByteBufferAllocator())

        let ch = try await bootstrap.bind(host: config.listenHost, port: port).get()
        self.channel = ch

        guard let addr = ch.localAddress, let boundPort = addr.port else {
            throw ServerError.bindFailed("Could not determine bound port")
        }
        return boundPort
    }

    public func stop() async throws {
        if let ch = channel {
            try? await ch.close()
        }
        if let g = group {
            try? await g.shutdownGracefully()
        }
        channel = nil
        group = nil
    }

    public var isRunning: Bool {
        channel?.isActive ?? false
    }
}

public enum ServerError: Error, Sendable {
    case bindFailed(String)
}
