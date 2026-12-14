import Foundation
import LLMServerModels

public struct SpeculativeDecodingResolver {
    let discovery: ModelDiscovery

    public init(discovery: ModelDiscovery = ModelDiscovery()) {
        self.discovery = discovery
    }

    public func resolve(
        request: OpenAIModels.ChatCompletionRequest,
        modelsDirectory: String,
        profile: SpeculativeDecodingProfile,
        draftModelPaths: [String: String],
        cachedListing: [ModelInfo]? = nil,
        defaultBlockSize: Int = SpeculativeDecodingLimits.defaultBlockSize
    ) -> SpeculativeDecodingResolution {
        let blockSize = SpeculativeDecodingLimits.clampBlockSize(request.blockSize ?? defaultBlockSize)
        if request.draftStrategy != nil || request.drafterPath != nil || request.draftModel != nil {
            return resolveRequestOverrides(
                request: request,
                modelsDirectory: modelsDirectory,
                profile: profile,
                defaultBlockSize: blockSize
            )
        }
        guard profile != .off else {
            return fallback(profile: profile, reason: "speculative decoding is disabled by profile")
        }
        if profile == .auto || profile == .mtp {
            let mtp = resolveMTP(MTPResolutionQuery(
                targetModelID: request.model,
                blockSize: blockSize,
                modelsDirectory: modelsDirectory,
                profile: profile,
                cachedListing: cachedListing,
                configuredDrafter: draftModelPaths[request.model]
            ))
            if mtp.isActive || profile == .mtp { return mtp }
        }
        guard let strategy = strategy(for: profile, blockSize: blockSize) else {
            return fallback(profile: profile, reason: "speculative decoding profile has no strategy")
        }
        if let configuredPath = draftModelPaths[request.model] {
            return resolveCandidate(CandidateResolution(
                targetModelID: request.model,
                drafter: configuredPath,
                drafterIsModelID: false,
                strategy: strategy,
                modelsDirectory: modelsDirectory,
                profile: profile
            ))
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
        return resolveCandidate(CandidateResolution(
            targetModelID: request.model,
            drafter: discoveredModelID,
            drafterIsModelID: true,
            strategy: strategy,
            modelsDirectory: modelsDirectory,
            profile: profile
        ))
    }

    private func resolveRequestOverrides(
        request: OpenAIModels.ChatCompletionRequest,
        modelsDirectory: String,
        profile: SpeculativeDecodingProfile,
        defaultBlockSize: Int
    ) -> SpeculativeDecodingResolution {
        if request.draftStrategy?.lowercased() == "mtp" {
            return resolveMTP(MTPResolutionQuery(
                targetModelID: request.model,
                blockSize: defaultBlockSize,
                modelsDirectory: modelsDirectory,
                profile: profile,
                adapterModelID: request.draftModel
            ))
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
        guard let strategy = strategy(for: request, blockSize: defaultBlockSize) else {
            return fallback(profile: profile, reason: "request draft strategy is missing or unsupported")
        }
        guard let candidate = request.drafterPath ?? request.draftModel else {
            return fallback(profile: profile, reason: "request drafter path is missing")
        }
        return resolveCandidate(CandidateResolution(
            targetModelID: request.model,
            drafter: candidate,
            drafterIsModelID: request.drafterPath == nil,
            strategy: strategy,
            modelsDirectory: modelsDirectory,
            profile: profile
        ))
    }
}
