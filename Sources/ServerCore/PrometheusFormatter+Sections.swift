import Foundation
import LLMServerModels

extension PrometheusFormatter {
    static func appendModelCounters(_ counters: [ModelTokenCounters], to lines: inout [String]) {
        appendHeader(
            name: "llmserverplus_prompt_tokens_total",
            type: "counter",
            help: "Cumulative local MLX prompt tokens (includes cached prefix tokens).",
            to: &lines
        )
        appendHeader(
            name: "llmserverplus_prompt_tokens_cached_total",
            type: "counter",
            help: "Cumulative local MLX prompt tokens served from cache.",
            to: &lines
        )
        appendHeader(
            name: "llmserverplus_generation_tokens_total",
            type: "counter",
            help: "Cumulative local MLX generated output tokens.",
            to: &lines
        )
        appendHeader(
            name: "llmserverplus_requests_total",
            type: "counter",
            help: "Cumulative local MLX requests by outcome status.",
            to: &lines
        )
        for entry in counters {
            let label = escapeLabelValue(entry.model)
            lines.append(#"llmserverplus_prompt_tokens_total{model="\#(label)"} \#(entry.promptTokens)"#)
            lines.append(#"llmserverplus_prompt_tokens_cached_total{model="\#(label)"} \#(entry.cachedPromptTokens)"#)
            lines.append(#"llmserverplus_generation_tokens_total{model="\#(label)"} \#(entry.generationTokens)"#)
            lines.append(#"llmserverplus_requests_total{model="\#(label)",status="ok"} \#(entry.completedRequests)"#)
            lines.append(#"llmserverplus_requests_total{model="\#(label)",status="error"} \#(entry.failedRequests)"#)
            lines.append(
                #"llmserverplus_requests_total{model="\#(label)",status="cancelled"} \#(entry.cancelledRequests)"#
            )
        }
        appendSpecDecodeCounters(counters, to: &lines)
    }

    static func appendSpecDecodeCounters(_ counters: [ModelTokenCounters], to lines: inout [String]) {
        let specEntries = counters.filter { $0.specDraftTokens > 0 || $0.specAcceptedTokens > 0 }
        guard !specEntries.isEmpty else { return }
        appendHeader(
            name: "llmserverplus_spec_decode_draft_tokens_total",
            type: "counter",
            help: "Cumulative speculative decoding draft tokens proposed.",
            to: &lines
        )
        appendHeader(
            name: "llmserverplus_spec_decode_accepted_tokens_total",
            type: "counter",
            help: "Cumulative speculative decoding draft tokens accepted.",
            to: &lines
        )
        for entry in specEntries {
            let label = escapeLabelValue(entry.model)
            lines.append(#"llmserverplus_spec_decode_draft_tokens_total{model="\#(label)"} \#(entry.specDraftTokens)"#)
            lines.append(
                #"llmserverplus_spec_decode_accepted_tokens_total{model="\#(label)"} \#(entry.specAcceptedTokens)"#
            )
        }
    }

    static func appendCacheCounters(_ cache: PrefixCacheStats, to lines: inout [String]) {
        appendCounter(
            name: "llmserverplus_prefix_cache_hits_total",
            help: "Cumulative request-level prefix cache hits.",
            value: cache.prefixCacheHits,
            to: &lines
        )
        appendCounter(
            name: "llmserverplus_prefix_cache_misses_total",
            help: "Cumulative request-level prefix cache misses.",
            value: cache.prefixCacheMisses,
            to: &lines
        )
        appendCounter(
            name: "llmserverplus_session_cache_hits_total",
            help: "Cumulative request-level session cache hits.",
            value: cache.sessionCacheHits,
            to: &lines
        )
        appendCounter(
            name: "llmserverplus_session_cache_misses_total",
            help: "Cumulative request-level session cache misses.",
            value: cache.sessionCacheMisses,
            to: &lines
        )
        appendCounter(
            name: "llmserverplus_prefix_cache_invalidations_total",
            help: "Cumulative model prefix cache invalidations.",
            value: cache.invalidations,
            to: &lines
        )
    }

    static func appendHistogram(
        name: String,
        help: String,
        histogram: HistogramSnapshot,
        to lines: inout [String]
    ) {
        appendHeader(name: name, type: "histogram", help: help, to: &lines)
        for bucket in histogram.buckets {
            guard let bound = formatDouble(bucket.upperBound) else { continue }
            lines.append(#"\#(name)_bucket{le="\#(bound)"} \#(bucket.count)"#)
        }
        lines.append(#"\#(name)_bucket{le="+Inf"} \#(histogram.count)"#)
        let sumStr = formatDouble(histogram.sum) ?? "0"
        lines.append("\(name)_sum \(sumStr)")
        lines.append("\(name)_count \(histogram.count)")
    }

    static func appendMemory(_ memory: MLXMemorySnapshot, to lines: inout [String]) {
        appendGauge(
            name: "llmserverplus_mlx_active_bytes",
            help: "Bytes currently allocated in active MLX arrays.",
            value: Double(memory.activeBytes),
            to: &lines
        )
        appendGauge(
            name: "llmserverplus_mlx_cache_bytes",
            help: "Bytes currently held in the MLX allocator cache.",
            value: Double(memory.cacheBytes),
            to: &lines
        )
        appendGauge(
            name: "llmserverplus_mlx_peak_bytes",
            help: "Peak bytes allocated by MLX since process start.",
            value: Double(memory.peakBytes),
            to: &lines
        )
        appendGauge(
            name: "llmserverplus_mlx_cache_limit_bytes",
            help: "Configured MLX allocator cache limit in bytes.",
            value: Double(memory.cacheLimitBytes),
            to: &lines
        )
        appendGauge(
            name: "llmserverplus_resident_weights_bytes",
            help: "Total weight bytes across ready resident local MLX models.",
            value: Double(memory.residentWeightsBytes),
            to: &lines
        )
        if let wiredLimitBytes = memory.appliedWiredLimitBytes {
            appendGauge(
                name: "llmserverplus_applied_wired_limit_bytes",
                help: "Configured Metal wired memory limit in bytes.",
                value: Double(wiredLimitBytes),
                to: &lines
            )
        }
    }
}
