import Foundation
import LLMServerModels

public struct SpeculativeDecodingResolution: Sendable, Equatable {
    public let profile: SpeculativeDecodingProfile
    public let strategy: DraftStrategy?
    public let drafterPath: String?
    public let fallbackReason: String?

    public init(
        profile: SpeculativeDecodingProfile,
        strategy: DraftStrategy? = nil,
        drafterPath: String? = nil,
        fallbackReason: String? = nil
    ) {
        self.profile = profile
        self.strategy = strategy
        self.drafterPath = drafterPath
        self.fallbackReason = fallbackReason
    }

    public var isActive: Bool {
        strategy != nil && drafterPath != nil
    }
}

public struct SpeculativeDecodingResolver {
    private let discovery: ModelDiscovery

    public init(discovery: ModelDiscovery = ModelDiscovery()) {
        self.discovery = discovery
    }

    public func resolve(
        request: OpenAIModels.ChatCompletionRequest,
        modelsDirectory: String,
        profile: SpeculativeDecodingProfile,
        draftModelPaths: [String: String],
        cachedListing: [ModelInfo]? = nil
    ) -> SpeculativeDecodingResolution {
        let requestOverrides = request.draftStrategy != nil || request.drafterPath != nil || request.draftModel != nil
        if requestOverrides {
            return resolveRequestOverrides(
                request: request,
                modelsDirectory: modelsDirectory,
                profile: profile
            )
        }

        guard profile != .off else {
            return fallback(profile: profile, reason: "speculative decoding is disabled by profile")
        }

        if profile == .auto || profile == .mtp {
            let mtp = resolveMTP(
                targetModelID: request.model,
                blockSize: 4,
                modelsDirectory: modelsDirectory,
                profile: profile,
                cachedListing: cachedListing
            )
            if mtp.isActive || profile == .mtp {
                return mtp
            }
        }

        guard let strategy = strategy(for: profile) else {
            return fallback(profile: profile, reason: "speculative decoding profile has no strategy")
        }
        if let configuredPath = draftModelPaths[request.model] {
            return resolve(
                targetModelID: request.model,
                drafter: configuredPath,
                drafterIsModelID: false,
                strategy: strategy,
                modelsDirectory: modelsDirectory,
                profile: profile
            )
        }
        guard
            let discoveredModelID = discovery.draftModelCandidates(
                for: request.model,
                at: modelsDirectory,
                listing: cachedListing
            ).first else
        {
            return fallback(profile: profile, reason: "no configured or discovered drafter model")
        }
        return resolve(
            targetModelID: request.model,
            drafter: discoveredModelID,
            drafterIsModelID: true,
            strategy: strategy,
            modelsDirectory: modelsDirectory,
            profile: profile
        )
    }

    private func resolveRequestOverrides(
        request: OpenAIModels.ChatCompletionRequest,
        modelsDirectory: String,
        profile: SpeculativeDecodingProfile
    ) -> SpeculativeDecodingResolution {
        if request.draftStrategy?.lowercased() == "mtp" {
            if let draftModel = request.draftModel {
                return resolveMTP(
                    targetModelID: request.model,
                    blockSize: request.blockSize ?? 4,
                    modelsDirectory: modelsDirectory,
                    profile: profile,
                    adapterModelID: draftModel
                )
            }
            return resolveMTP(
                targetModelID: request.model,
                blockSize: request.blockSize ?? 4,
                modelsDirectory: modelsDirectory,
                profile: profile
            )
        }
        if request.draftStrategy == nil, let draftModel = request.draftModel, request.drafterPath == nil {
            guard
                let drafterURL = modelURL(for: draftModel, in: modelsDirectory),
                discovery.isValidModel(at: drafterURL) else
            {
                return fallback(profile: profile, reason: "request drafter model is missing or invalid")
            }
            return .init(profile: profile, drafterPath: drafterURL.path)
        }
        guard let strategy = strategy(for: request) else {
            return fallback(profile: profile, reason: "request draft strategy is missing or unsupported")
        }
        guard let candidate = request.drafterPath ?? request.draftModel else {
            return fallback(profile: profile, reason: "request drafter path is missing")
        }
        return resolve(
            targetModelID: request.model,
            drafter: candidate,
            drafterIsModelID: request.drafterPath == nil,
            strategy: strategy,
            modelsDirectory: modelsDirectory,
            profile: profile
        )
    }

    private func resolveMTP(
        targetModelID: String,
        blockSize: Int,
        modelsDirectory: String,
        profile: SpeculativeDecodingProfile,
        adapterModelID: String? = nil,
        cachedListing: [ModelInfo]? = nil
    ) -> SpeculativeDecodingResolution {
        guard
            let targetURL = modelURL(for: targetModelID, in: modelsDirectory),
            discovery.isValidModel(at: targetURL) else
        {
            return fallback(profile: profile, reason: "target model is unavailable for speculative decoding")
        }
        if discovery.mtpHiddenLayerCount(at: targetURL) > 0 {
            return .init(
                profile: profile,
                strategy: .mtp(blockSize: blockSize),
                drafterPath: targetURL.path
            )
        }
        if let adapterModelID {
            guard
                let adapterURL = modelURL(for: adapterModelID, in: modelsDirectory),
                discovery.isValidModel(at: adapterURL),
                discovery.isMTPDrafter(at: adapterURL) else
            {
                return fallback(profile: profile, reason: "request MTP adapter is missing or invalid")
            }
            return .init(
                profile: profile,
                strategy: .mtp(blockSize: blockSize),
                drafterPath: adapterURL.path
            )
        }
        if
            let adapterID = discovery.draftModelCandidates(
                for: targetModelID,
                at: modelsDirectory,
                listing: cachedListing
            ).first(where: { candidate in
                guard let url = modelURL(for: candidate, in: modelsDirectory) else { return false }
                return discovery.isMTPDrafter(at: url)
            }),
            let adapterURL = modelURL(for: adapterID, in: modelsDirectory)
        {
            return .init(
                profile: profile,
                strategy: .mtp(blockSize: blockSize),
                drafterPath: adapterURL.path
            )
        }
        return fallback(profile: profile, reason: "target model does not declare MTP layers")
    }

    private func resolve(
        targetModelID: String,
        drafter: String,
        drafterIsModelID: Bool,
        strategy: DraftStrategy,
        modelsDirectory: String,
        profile: SpeculativeDecodingProfile
    ) -> SpeculativeDecodingResolution {
        guard
            let targetURL = modelURL(for: targetModelID, in: modelsDirectory),
            discovery.isValidModel(at: targetURL) else
        {
            return fallback(profile: profile, reason: "target model is unavailable for speculative decoding")
        }
        let targetCapabilities = discovery.capabilities(at: targetURL, modelID: targetModelID)
        guard targetCapabilities.speculativeDecoding else {
            return fallback(profile: profile, reason: "target model does not support speculative decoding")
        }
        guard let drafterURL = drafterURL(drafter, isModelID: drafterIsModelID, in: modelsDirectory) else {
            return fallback(profile: profile, reason: "drafter path is outside the models directory")
        }
        guard discovery.isValidModel(at: drafterURL) else {
            return fallback(profile: profile, reason: "drafter model is missing or invalid")
        }
        let drafterCapabilities = discovery.capabilities(at: drafterURL)
        guard drafterCapabilities.speculativeDecoding else {
            return fallback(profile: profile, reason: "drafter model is incompatible with speculative decoding")
        }
        let targetType = discovery.modelType(at: targetURL)
        let drafterType = discovery.modelType(at: drafterURL)
        let dflashCompatible = strategy.usesBlockDiffusion && discovery.isDFlashDrafter(at: drafterURL)
        guard dflashCompatible || (!targetType.isEmpty && targetType == drafterType) else {
            return fallback(profile: profile, reason: "drafter model type does not match the target model")
        }
        return .init(profile: profile, strategy: strategy, drafterPath: drafterURL.path)
    }

    private func strategy(for request: OpenAIModels.ChatCompletionRequest) -> DraftStrategy? {
        switch request.draftStrategy?.lowercased() {
        case "dflash": .dflash(blockSize: request.blockSize ?? 4)
        case "ddtree": .ddtree(branchingBudget: request.branchingBudget ?? 16, blockSize: request.blockSize ?? 4)
        case "mtp": .mtp(blockSize: request.blockSize ?? 4)
        default: nil
        }
    }

    private func strategy(for profile: SpeculativeDecodingProfile) -> DraftStrategy? {
        switch profile {
        case .auto, .dflash: .dflash(blockSize: 4)
        case .ddtree: .ddtree(branchingBudget: 16, blockSize: 4)
        case .mtp: .mtp(blockSize: 4)
        case .off: nil
        }
    }

    private func modelURL(for modelID: String, in modelsDirectory: String) -> URL? {
        guard !modelID.isEmpty, !modelID.split(separator: "/").contains("..") else { return nil }
        return containedURL(
            URL(fileURLWithPath: modelsDirectory).appendingPathComponent(modelID, isDirectory: true),
            in: modelsDirectory
        )
    }

    private func drafterURL(_ drafter: String, isModelID: Bool, in modelsDirectory: String) -> URL? {
        if isModelID {
            return modelURL(for: drafter, in: modelsDirectory)
        }
        let url = URL(fileURLWithPath: drafter, relativeTo: URL(fileURLWithPath: modelsDirectory))
        return containedURL(url, in: modelsDirectory)
    }

    private func containedURL(_ url: URL, in modelsDirectory: String) -> URL? {
        let root = URL(fileURLWithPath: modelsDirectory).resolvingSymlinksInPath().standardizedFileURL
        let candidate = url.resolvingSymlinksInPath().standardizedFileURL
        let rootPath = root.path
        let candidatePath = candidate.path
        guard candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/") else { return nil }
        return candidate
    }

    private func fallback(profile: SpeculativeDecodingProfile, reason: String) -> SpeculativeDecodingResolution {
        .init(profile: profile, fallbackReason: reason)
    }
}
