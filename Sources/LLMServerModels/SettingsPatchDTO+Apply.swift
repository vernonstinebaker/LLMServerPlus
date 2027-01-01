import Foundation

public extension SettingsPatchDTO {
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(port, forKey: .port)
        try c.encodeIfPresent(modelsDirectory, forKey: .modelsDirectory)
        try encodeOptional(authToken, into: &c, forKey: .authToken)
        try c.encodeIfPresent(allowedOrigins, forKey: .allowedOrigins)
        try c.encodeIfPresent(trustLoopback, forKey: .trustLoopback)
        try c.encodeIfPresent(listenHost, forKey: .listenHost)
        try c.encodeIfPresent(mcpEnabled, forKey: .mcpEnabled)
        try c.encodeIfPresent(logLevel, forKey: .logLevel)
        try c.encodeIfPresent(modelIdleTimeoutSeconds, forKey: .modelIdleTimeoutSeconds)
        try c.encodeIfPresent(maxCachedModels, forKey: .maxCachedModels)
        try c.encodeIfPresent(maxConcurrentInferenceSlots, forKey: .maxConcurrentInferenceSlots)
        try c.encodeIfPresent(maxInferenceQueueDepth, forKey: .maxInferenceQueueDepth)
        try c.encodeIfPresent(maxPrefixCachesPerModel, forKey: .maxPrefixCachesPerModel)
        try c.encodeIfPresent(maxPrefixKeyTokens, forKey: .maxPrefixKeyTokens)
        try c.encodeIfPresent(implicitSessionReuseFromUser, forKey: .implicitSessionReuseFromUser)
        try c.encodeIfPresent(implicitSessionReuseFromPrefix, forKey: .implicitSessionReuseFromPrefix)
        try c.encodeIfPresent(maxCarriedSessions, forKey: .maxCarriedSessions)
        try c.encodeIfPresent(enableDiskCache, forKey: .enableDiskCache)
        try encodeOptional(diskCacheDirectory, into: &c, forKey: .diskCacheDirectory)
        try c.encodeIfPresent(diskCacheMaxGB, forKey: .diskCacheMaxGB)
        try c.encodeIfPresent(kvCachePolicy, forKey: .kvCachePolicy)
        try encodeOptional(localTopP, into: &c, forKey: .localTopP)
        try encodeOptional(localKVBits, into: &c, forKey: .localKVBits)
        try encodeOptional(localKVGroupSize, into: &c, forKey: .localKVGroupSize)
        try encodeOptional(localQuantizedKVStart, into: &c, forKey: .localQuantizedKVStart)
        try encodeOptional(localMaxKVSize, into: &c, forKey: .localMaxKVSize)
        try encodeOptional(localPrefillStepSize, into: &c, forKey: .localPrefillStepSize)
        try encodeOptional(localWiredLimitMB, into: &c, forKey: .localWiredLimitMB)
        try c.encodeIfPresent(localStreamMode, forKey: .localStreamMode)
        try c.encodeIfPresent(enablePromptLookup, forKey: .enablePromptLookup)
        try c.encodeIfPresent(runtimeProfile, forKey: .runtimeProfile)
        try c.encodeIfPresent(speculativeDecodingProfile, forKey: .speculativeDecodingProfile)
        try c.encodeIfPresent(speculativeBlockSize, forKey: .speculativeBlockSize)
        try encodeOptional(maxPromptTokens, into: &c, forKey: .maxPromptTokens)
        try encodeOptional(maxQueueWaitMs, into: &c, forKey: .maxQueueWaitMs)
        try c.encodeIfPresent(draftModelPaths, forKey: .draftModelPaths)
        try c.encodeIfPresent(distributedInference, forKey: .distributedInference)
    }

    func apply(to config: ServerConfig) -> ServerConfig {
        // Redaction contract: omitted/nil keeps the stored token; an explicit
        // empty string clears it.
        let effectiveAuthToken: String?? = switch authToken {
        case nil, .some(.none):
            nil
        case .some(.some("")):
            .some(nil)
        case let .some(.some(value)):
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
            diskCacheDirectory: diskCacheDirectory,
            diskCacheMaxGB: diskCacheMaxGB,
            kvCachePolicy: kvCachePolicy,
            localTopP: localTopP,
            localKVBits: localKVBits,
            localKVGroupSize: localKVGroupSize,
            localQuantizedKVStart: localQuantizedKVStart,
            localMaxKVSize: localMaxKVSize,
            localPrefillStepSize: localPrefillStepSize,
            localWiredLimitMB: localWiredLimitMB,
            localStreamMode: localStreamMode,
            enablePromptLookup: enablePromptLookup,
            runtimeProfile: runtimeProfile,
            speculativeDecodingProfile: speculativeDecodingProfile,
            speculativeBlockSize: speculativeBlockSize,
            draftModelPaths: draftModelPaths,
            distributedInference: distributedInference,
            maxPromptTokens: maxPromptTokens,
            maxQueueWaitMs: maxQueueWaitMs
        )
    }

    private func encodeOptional(
        _ value: (some Encodable)??,
        into container: inout KeyedEncodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws {
        switch value {
        case .none:
            break
        case .some(.none):
            try container.encodeNil(forKey: key)
        case let .some(.some(wrapped)):
            try container.encode(wrapped, forKey: key)
        }
    }
}
