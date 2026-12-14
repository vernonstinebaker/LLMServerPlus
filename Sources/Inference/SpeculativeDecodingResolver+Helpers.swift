import Foundation
import LLMServerModels

extension SpeculativeDecodingResolver {
    struct CandidateResolution {
        let targetModelID: String
        let drafter: String
        let drafterIsModelID: Bool
        let strategy: DraftStrategy
        let modelsDirectory: String
        let profile: SpeculativeDecodingProfile
    }

    struct MTPResolutionQuery {
        let targetModelID: String
        let blockSize: Int
        let modelsDirectory: String
        let profile: SpeculativeDecodingProfile
        var adapterModelID: String?
        var cachedListing: [ModelInfo]?
        var configuredDrafter: String?
    }

    func resolveMTP(_ query: MTPResolutionQuery) -> SpeculativeDecodingResolution {
        guard
            let targetURL = modelURL(for: query.targetModelID, in: query.modelsDirectory),
            discovery.isValidModel(at: targetURL) else
        {
            return fallback(profile: query.profile, reason: "target model is unavailable for speculative decoding")
        }
        if discovery.mtpHiddenLayerCount(at: targetURL) > 0 {
            return .init(
                profile: query.profile,
                strategy: .mtp(blockSize: query.blockSize),
                drafterPath: targetURL.path
            )
        }
        if let adapterModelID = query.adapterModelID {
            guard
                let adapterURL = modelURL(for: adapterModelID, in: query.modelsDirectory),
                discovery.isValidModel(at: adapterURL),
                discovery.isMTPDrafter(at: adapterURL) else
            {
                return fallback(profile: query.profile, reason: "request MTP adapter is missing or invalid")
            }
            return .init(
                profile: query.profile,
                strategy: .mtp(blockSize: query.blockSize),
                drafterPath: adapterURL.path
            )
        }
        if
            let configuredDrafter = query.configuredDrafter,
            let configuredURL = mtpURL(for: configuredDrafter, in: query.modelsDirectory)
        {
            return .init(
                profile: query.profile,
                strategy: .mtp(blockSize: query.blockSize),
                drafterPath: configuredURL.path
            )
        }
        if
            let adapterID = firstDiscoveredMTPAdapter(query),
            let adapterURL = modelURL(for: adapterID, in: query.modelsDirectory)
        {
            return .init(
                profile: query.profile,
                strategy: .mtp(blockSize: query.blockSize),
                drafterPath: adapterURL.path
            )
        }
        return fallback(profile: query.profile, reason: "target model does not declare MTP layers")
    }

    private func firstDiscoveredMTPAdapter(_ query: MTPResolutionQuery) -> String? {
        discovery.draftModelCandidates(
            for: query.targetModelID,
            at: query.modelsDirectory,
            listing: query.cachedListing
        ).first { candidate in
            guard let url = modelURL(for: candidate, in: query.modelsDirectory) else { return false }
            return discovery.isMTPDrafter(at: url)
        }
    }

    func resolveCandidate(_ input: CandidateResolution) -> SpeculativeDecodingResolution {
        guard
            let targetURL = modelURL(for: input.targetModelID, in: input.modelsDirectory),
            discovery.isValidModel(at: targetURL) else
        {
            return fallback(profile: input.profile, reason: "target model is unavailable for speculative decoding")
        }
        guard
            let drafterURL = drafterURL(
                input.drafter,
                isModelID: input.drafterIsModelID,
                in: input.modelsDirectory
            ) else
        {
            return fallback(profile: input.profile, reason: "drafter path is outside the models directory")
        }
        guard discovery.isValidModel(at: drafterURL) else {
            return fallback(profile: input.profile, reason: "drafter model is missing or invalid")
        }
        guard discovery.capabilities(at: drafterURL).speculativeDecoding else {
            return fallback(profile: input.profile, reason: "drafter model is incompatible with speculative decoding")
        }
        let dflashCompatible = input.strategy.usesBlockDiffusion && discovery.isDFlashDrafter(at: drafterURL)
        if !dflashCompatible {
            guard discovery.capabilities(at: targetURL, modelID: input.targetModelID).speculativeDecoding else {
                return fallback(profile: input.profile, reason: "target model does not support speculative decoding")
            }
            let targetType = discovery.modelType(at: targetURL)
            let drafterType = discovery.modelType(at: drafterURL)
            guard !targetType.isEmpty, targetType == drafterType else {
                return fallback(profile: input.profile, reason: "drafter model type does not match the target model")
            }
        }
        return .init(profile: input.profile, strategy: input.strategy, drafterPath: drafterURL.path)
    }

    func strategy(for request: OpenAIModels.ChatCompletionRequest, blockSize: Int) -> DraftStrategy? {
        switch request.draftStrategy?.lowercased() {
        case "dflash": .dflash(blockSize: blockSize)
        case "ddtree": .ddtree(branchingBudget: request.branchingBudget ?? 16, blockSize: blockSize)
        case "dflash2": .dflash2(drafterPath: request.drafterPath ?? "", blockSize: blockSize)
        case "mtp": .mtp(blockSize: blockSize)
        default: nil
        }
    }

    func strategy(for profile: SpeculativeDecodingProfile, blockSize: Int) -> DraftStrategy? {
        switch profile {
        case .auto, .dflash: .dflash(blockSize: blockSize)
        case .ddtree: .ddtree(branchingBudget: 16, blockSize: blockSize)
        case .mtp: .mtp(blockSize: blockSize)
        case .off: nil
        }
    }

    private func mtpURL(for drafter: String, in modelsDirectory: String) -> URL? {
        let candidates = [
            drafterURL(drafter, isModelID: false, in: modelsDirectory),
            modelURL(for: drafter, in: modelsDirectory)
        ]
        return candidates.compactMap(\.self).first { discovery.isValidModel(at: $0) && discovery.isMTPDrafter(at: $0) }
    }

    func modelURL(for modelID: String, in modelsDirectory: String) -> URL? {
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
        guard candidate.path == root.path || candidate.path.hasPrefix(root.path + "/") else { return nil }
        return candidate
    }

    func fallback(profile: SpeculativeDecodingProfile, reason: String) -> SpeculativeDecodingResolution {
        .init(profile: profile, fallbackReason: reason)
    }
}
