import Foundation

public extension SettingsDTO {
    func apply(to config: ServerConfig) -> ServerConfig {
        let effectiveAuthToken: String?? = switch authToken {
        case nil:
            nil
        case .some(""):
            .some(nil)
        case let .some(value):
            .some(value)
        }
        return config.with(
            port: port,
            modelsDirectory: modelsDirectory,
            authToken: effectiveAuthToken,
            allowedOrigins: allowedOrigins,
            trustLoopback: trustLoopback,
            listenHost: listenHost,
            mcpEnabled: mcpEnabled,
            logLevel: logLevel,
            modelIdleTimeoutSeconds: modelIdleTimeoutSeconds,
            maxCachedModels: maxCachedModels,
            maxConcurrentInferenceSlots: maxConcurrentInferenceSlots,
            maxInferenceQueueDepth: maxInferenceQueueDepth,
            maxPrefixCachesPerModel: maxPrefixCachesPerModel,
            maxPrefixKeyTokens: maxPrefixKeyTokens,
            implicitSessionReuseFromUser: implicitSessionReuseFromUser,
            implicitSessionReuseFromPrefix: implicitSessionReuseFromPrefix,
            maxCarriedSessions: maxCarriedSessions,
            enableDiskCache: enableDiskCache,
            diskCacheDirectory: .some(diskCacheDirectory),
            diskCacheMaxGB: diskCacheMaxGB,
            kvCachePolicy: kvCachePolicy,
            localTopP: .some(localTopP),
            localKVBits: .some(localKVBits),
            localKVGroupSize: .some(localKVGroupSize),
            localQuantizedKVStart: .some(localQuantizedKVStart),
            localMaxKVSize: .some(localMaxKVSize),
            localPrefillStepSize: .some(localPrefillStepSize),
            localWiredLimitMB: .some(localWiredLimitMB),
            localStreamMode: localStreamMode,
            enablePromptLookup: enablePromptLookup,
            runtimeProfile: runtimeProfile,
            speculativeDecodingProfile: speculativeDecodingProfile,
            speculativeBlockSize: speculativeBlockSize,
            draftModelPaths: draftModelPaths,
            distributedInference: distributedInference,
            maxPromptTokens: .some(maxPromptTokens),
            maxQueueWaitMs: .some(maxQueueWaitMs)
        )
    }
}
