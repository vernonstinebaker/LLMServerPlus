import Foundation
import MLXEmbedders
@preconcurrency import MLXLMCommon
import Testing

struct VMLXSurfaceAuditTests {
    @Test("vmlx package exports MLXEmbedders and embedding model configuration presets")
    func exportsEmbeddersProduct() {
        let config = ModelConfiguration.bge_small
        #expect(!config.name.isEmpty)
    }

    @Test("vmlx UserInput supports image, video, and audio media containers")
    func userInputSupportsAllMediaContainers() {
        let image = UserInput.Image.url(URL(string: "https://example.com/image.png")!)
        let video = UserInput.Video.url(URL(string: "https://example.com/video.mp4")!)
        let audio = UserInput.Audio.url(URL(string: "https://example.com/audio.mp3")!)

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

    @Test("vmlx batch generate parameters still expose speculative decoding and batching controls")
    func generateParametersExposeBatchingAndSpeculativeControls() {
        let parameters = GenerateParameters()

        #expect(parameters.compiledBatchBuckets == [1, 2, 4])
        #expect(parameters.enableCompiledBatchDecode == false)
        #expect(parameters.draftStrategy == nil)
    }
}
