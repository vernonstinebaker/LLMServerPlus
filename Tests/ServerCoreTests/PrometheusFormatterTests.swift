import Foundation
import LLMServerModels
@testable import ServerCore
import Testing

struct PrometheusFormatterTests {
    @Test("escapes label values for backslash, quote, and newline")
    func escapesLabelValues() {
        let raw = "org/model\"v1\\alpha\nbeta"
        #expect(PrometheusFormatter.escapeLabelValue(raw) == #"org/model\"v1\\alpha\nbeta"#)
    }

    @Test("suppresses non-finite double values")
    func suppressesNonFiniteDoubles() {
        #expect(PrometheusFormatter.formatDouble(.nan) == nil)
        #expect(PrometheusFormatter.formatDouble(.infinity) == nil)
        #expect(PrometheusFormatter.formatDouble(-.infinity) == nil)
        #expect(PrometheusFormatter.formatDouble(42.5) == "42.5")
    }

    @Test("formats empty snapshot cleanly without speculative or memory families")
    func formatsEmptySnapshot() {
        let snapshot = LocalMetricsSnapshot(
            processStartTimeSeconds: 1_700_000_000.25,
            queueStatus: QueueStatusSnapshot(queueDepth: 0, activeSlots: 0, queueCapacity: 10, slotCapacity: 1),
            prefixCache: PrefixCacheStats()
        )
        let output = PrometheusFormatter.format(snapshot, version: "2027-01-02")
        #expect(output.contains(#"llmserverplus_build_info{version="2027-01-02"} 1"#))
        #expect(output.contains("llmserverplus_process_start_time_seconds 1700000000.250"))
        #expect(output.contains("llmserverplus_requests_running 0"))
        #expect(output.contains("llmserverplus_live_decode_tokens_per_second 0"))
        #expect(output.contains(#"llmserverplus_time_to_first_token_seconds_bucket{le="+Inf"} 0"#))
        #expect(!output.contains("llmserverplus_spec_decode_draft_tokens_total"))
        #expect(!output.contains("llmserverplus_mlx_active_bytes"))
    }

    @Test("formats populated snapshot with resident models, counters, spec decode, histograms, and memory")
    func formatsPopulatedSnapshot() {
        let snapshot = LocalMetricsSnapshot(
            processStartTimeSeconds: 1_700_000_100,
            queueStatus: QueueStatusSnapshot(queueDepth: 2, activeSlots: 1, queueCapacity: 8, slotCapacity: 2),
            prefixCache: PrefixCacheStats(
                hits: 5,
                misses: 3,
                invalidations: 1,
                sessionCacheHits: 2,
                sessionCacheMisses: 1,
                prefixCacheHits: 3,
                prefixCacheMisses: 2
            ),
            residentModels: [
                ResidentModelSnapshot(model: "org/ready", state: .ready, weightsBytes: 4096, activeGenerations: 1),
                ResidentModelSnapshot(model: "org/loading", state: .loading, weightsBytes: 0, activeGenerations: 0)
            ],
            modelCounters: [
                ModelTokenCounters(
                    model: "org/ready",
                    promptTokens: 120,
                    cachedPromptTokens: 40,
                    generationTokens: 60,
                    completedRequests: 3,
                    failedRequests: 1,
                    cancelledRequests: 2,
                    specDraftTokens: 32,
                    specAcceptedTokens: 24
                )
            ],
            throughput: LiveThroughputSnapshot(
                activePrefilling: 0,
                activeDecoding: 1,
                liveDecodeTokensPerSecond: 48.5,
                lastDecodeTokensPerSecond: 52.25,
                lastPrefillTokensPerSecond: 410.5,
                lastModel: "org/ready"
            ),
            ttftSeconds: HistogramSnapshot(
                buckets: [
                    HistogramBucket(upperBound: 0.1, count: 1),
                    HistogramBucket(upperBound: 0.5, count: 2)
                ],
                sum: 0.35,
                count: 2
            ),
            tpotSeconds: HistogramSnapshot(
                buckets: [HistogramBucket(upperBound: 0.02, count: 1)],
                sum: 0.018,
                count: 1
            ),
            memory: MLXMemorySnapshot(
                activeBytes: 1000,
                cacheBytes: 500,
                peakBytes: 2000,
                cacheLimitBytes: 4000,
                residentWeightsBytes: 4096,
                appliedWiredLimitBytes: 8192
            )
        )
        let output = PrometheusFormatter.format(snapshot, version: "test")
        #expect(output.contains(#"llmserverplus_model_loaded{model="org/ready",state="ready"} 1"#))
        #expect(output.contains(#"llmserverplus_model_loaded{model="org/loading",state="loading"} 1"#))
        #expect(output.contains(#"llmserverplus_prompt_tokens_total{model="org/ready"} 120"#))
        #expect(output.contains(#"llmserverplus_prompt_tokens_cached_total{model="org/ready"} 40"#))
        #expect(output.contains(#"llmserverplus_generation_tokens_total{model="org/ready"} 60"#))
        #expect(output.contains(#"llmserverplus_requests_total{model="org/ready",status="ok"} 3"#))
        #expect(output.contains(#"llmserverplus_requests_total{model="org/ready",status="error"} 1"#))
        #expect(output.contains(#"llmserverplus_requests_total{model="org/ready",status="cancelled"} 2"#))
        #expect(output.contains(#"llmserverplus_spec_decode_draft_tokens_total{model="org/ready"} 32"#))
        #expect(output.contains(#"llmserverplus_spec_decode_accepted_tokens_total{model="org/ready"} 24"#))
        #expect(output.contains(#"llmserverplus_last_decode_tokens_per_second{model="org/ready"} 52.25"#))
        #expect(output.contains(#"llmserverplus_time_to_first_token_seconds_bucket{le="0.1"} 1"#))
        #expect(output.contains(#"llmserverplus_time_to_first_token_seconds_bucket{le="+Inf"} 2"#))
        #expect(output.contains("llmserverplus_mlx_active_bytes 1000"))
        #expect(output.contains("llmserverplus_applied_wired_limit_bytes 8192"))
    }
}
