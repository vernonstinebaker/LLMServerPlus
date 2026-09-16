import Foundation
import MLXEmbedders
@preconcurrency import MLXLMCommon
import Testing

struct VMLXSurfaceAuditTests {
    @Test("vmlx package exports MLXEmbedders and embedding model configuration presets")
    func exportsEmbeddersProduct() {
        let config = MLXEmbedders.ModelConfiguration.bge_small
        #expect(!config.name.isEmpty)
    }

    @Test("vmlx UserInput supports image, video, and audio media containers")
    func userInputSupportsAllMediaContainers() throws {
        let imageURL = try #require(URL(string: "https://example.com/image.png"))
        let videoURL = try #require(URL(string: "https://example.com/video.mp4"))
        let audioURL = try #require(URL(string: "https://example.com/audio.mp3"))
        let image = UserInput.Image.url(imageURL)
        let video = UserInput.Video.url(videoURL)
        let audio = UserInput.Audio.url(audioURL)

        let input = UserInput(
            prompt: "describe media",
            images: [image],
            videos: [video],
            audios: [audio]
        )

        #expect(input.images.count == 1)
        #expect(input.videos.count == 1)
        #expect(input.audios.count == 1)
    }

    @Test("vmlx cache coordinator exposes tiered cache components")
    func cacheCoordinatorExposesTieredComponents() {
        let coordinator = CacheCoordinator(config: CacheCoordinatorConfig())

        #expect(coordinator.pagedCache != nil)
        #expect(coordinator.diskCache == nil)
    }

    @Test("vmlx cache coordinator exposes disk tier when enabled")
    func cacheCoordinatorExposesDiskTierWhenEnabled() {
        let coordinator = CacheCoordinator(config: CacheCoordinatorConfig(
            enableDiskCache: true,
            diskCacheDir: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        ))

        #expect(coordinator.pagedCache != nil)
        #expect(coordinator.diskCache != nil)
    }

    @Test("vmlx batch generate parameters still expose speculative decoding and batching controls")
    func generateParametersExposeBatchingAndSpeculativeControls() {
        let parameters = GenerateParameters()

        #expect(parameters.compiledBatchBuckets == [1, 2, 4])
        #expect(parameters.enableCompiledBatchDecode == false)
        #expect(parameters.draftStrategy == nil)
    }
}
