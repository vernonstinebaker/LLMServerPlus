import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import LLMServerModels
import Inference

public actor LLMServer: Sendable {
    private var group: MultiThreadedEventLoopGroup?
    private var channel: Channel?

    public let port: Int
    public let modelService: any ModelService
    public let config: ServerConfig

    public init(config: ServerConfig, modelService: (any ModelService)? = nil) {
        self.config = config
        self.port = config.port
        self.modelService = modelService ?? StubModelService(modelsDirectory: config.modelsDirectory)
    }

    public func start() async throws -> Int {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: System.coreCount)
        self.group = group

        let bootstrap = ServerBootstrap(group: group)
            .serverChannelOption(ChannelOptions.backlog, value: 256)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { [modelService, config] channel in
                channel.pipeline.configureHTTPServerPipeline().flatMap {
                    channel.pipeline.addHandler(
                        RequestHandler(modelService: modelService, config: config)
                    )
                }
            }
            .childChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(ChannelOptions.socketOption(.tcp_nodelay), value: 1)
            .childChannelOption(ChannelOptions.maxMessagesPerRead, value: 16)
            .childChannelOption(ChannelOptions.recvAllocator, value: AdaptiveRecvByteBufferAllocator())

        let ch = try await bootstrap.bind(host: "0.0.0.0", port: port).get()
        self.channel = ch

        return ch.localAddress!.port!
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
