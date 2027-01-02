import Foundation
import LLMServerModels

extension PrometheusFormatter {
    static func appendBuildAndUptime(
        _ snapshot: LocalMetricsSnapshot,
        version: String,
        to lines: inout [String]
    ) {
        let escapedVersion = escapeLabelValue(version)
        appendHeader(
            name: "llmserverplus_build_info",
            type: "gauge",
            help: "Constant 1 with version label for llmserverplus.",
            to: &lines
        )
        lines.append(#"llmserverplus_build_info{version="\#(escapedVersion)"} 1"#)
        if let startTime = formatFullPrecisionDouble(snapshot.processStartTimeSeconds) {
            appendHeader(
                name: "llmserverplus_process_start_time_seconds",
                type: "gauge",
                help: "Start time of the server process since unix epoch in seconds.",
                to: &lines
            )
            lines.append("llmserverplus_process_start_time_seconds \(startTime)")
        }
    }

    static func appendQueueAndThroughput(_ snapshot: LocalMetricsSnapshot, to lines: inout [String]) {
        let queue = snapshot.queueStatus
        let throughput = snapshot.throughput
        appendGauge(
            name: "llmserverplus_requests_running",
            help: "Number of local MLX requests currently executing.",
            value: Double(queue.activeSlots),
            to: &lines
        )
        appendGauge(
            name: "llmserverplus_requests_waiting",
            help: "Number of local MLX requests waiting in the queue.",
            value: Double(queue.queueDepth),
            to: &lines
        )
        appendGauge(
            name: "llmserverplus_requests_prefilling",
            help: "Number of in-flight local MLX requests awaiting their first token.",
            value: Double(throughput.activePrefilling),
            to: &lines
        )
        appendGauge(
            name: "llmserverplus_requests_decoding",
            help: "Number of in-flight local MLX requests currently streaming tokens.",
            value: Double(throughput.activeDecoding),
            to: &lines
        )
        appendGauge(
            name: "llmserverplus_slot_capacity",
            help: "Maximum concurrent local MLX inference slots.",
            value: Double(queue.slotCapacity),
            to: &lines
        )
        appendGauge(
            name: "llmserverplus_queue_capacity",
            help: "Maximum pending local MLX request queue depth.",
            value: Double(queue.queueCapacity),
            to: &lines
        )
        appendGauge(
            name: "llmserverplus_live_decode_tokens_per_second",
            help: "Approximate aggregate decode throughput across active streaming local MLX requests.",
            value: throughput.liveDecodeTokensPerSecond,
            to: &lines
        )
        appendLastTurnRates(throughput, to: &lines)
    }

    static func appendLastTurnRates(_ throughput: LiveThroughputSnapshot, to lines: inout [String]) {
        let labelSuffix = if let model = throughput.lastModel, !model.isEmpty {
            #"{model="\#(escapeLabelValue(model))"}"#
        } else {
            ""
        }
        if let lastDecode = throughput.lastDecodeTokensPerSecond, let formatted = formatDouble(lastDecode) {
            appendHeader(
                name: "llmserverplus_last_decode_tokens_per_second",
                type: "gauge",
                help: "Decode tokens per second from the most recent completed local MLX request.",
                to: &lines
            )
            lines.append("llmserverplus_last_decode_tokens_per_second\(labelSuffix) \(formatted)")
        }
        if let lastPrefill = throughput.lastPrefillTokensPerSecond, let formatted = formatDouble(lastPrefill) {
            appendHeader(
                name: "llmserverplus_last_prefill_tokens_per_second",
                type: "gauge",
                help: "Prefill tokens per second from the most recent completed local MLX request.",
                to: &lines
            )
            lines.append("llmserverplus_last_prefill_tokens_per_second\(labelSuffix) \(formatted)")
        }
    }

    static func appendResidentModels(_ models: [ResidentModelSnapshot], to lines: inout [String]) {
        appendHeader(
            name: "llmserverplus_model_loaded",
            type: "gauge",
            help: "Resident local MLX models in unified memory (1 for loaded or loading).",
            to: &lines
        )
        appendHeader(
            name: "llmserverplus_model_weights_bytes",
            type: "gauge",
            help: "On-disk weight size in bytes of resident local MLX models.",
            to: &lines
        )
        appendHeader(
            name: "llmserverplus_model_active_generations",
            type: "gauge",
            help: "Number of active generations on each resident local MLX model.",
            to: &lines
        )
        for entry in models {
            let modelLabel = escapeLabelValue(entry.model)
            let stateLabel = escapeLabelValue(entry.state.rawValue)
            lines.append(#"llmserverplus_model_loaded{model="\#(modelLabel)",state="\#(stateLabel)"} 1"#)
            lines.append(#"llmserverplus_model_weights_bytes{model="\#(modelLabel)"} \#(entry.weightsBytes)"#)
            lines.append(#"llmserverplus_model_active_generations{model="\#(modelLabel)"} \#(entry.activeGenerations)"#)
        }
    }
}
