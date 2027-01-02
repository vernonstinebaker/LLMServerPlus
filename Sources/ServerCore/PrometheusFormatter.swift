import Foundation
import LLMServerModels

public enum PrometheusFormatter {
    public static func format(_ snapshot: LocalMetricsSnapshot, version: String) -> String {
        var lines: [String] = []
        appendBuildAndUptime(snapshot, version: version, to: &lines)
        appendQueueAndThroughput(snapshot, to: &lines)
        appendResidentModels(snapshot.residentModels, to: &lines)
        appendModelCounters(snapshot.modelCounters, to: &lines)
        appendCacheCounters(snapshot.prefixCache, to: &lines)
        appendHistogram(
            name: "llmserverplus_time_to_first_token_seconds",
            help: "Time to first streamed token in seconds for local MLX requests.",
            histogram: snapshot.ttftSeconds,
            to: &lines
        )
        appendHistogram(
            name: "llmserverplus_time_per_output_token_seconds",
            help: "Average time per output token in seconds for completed local MLX requests.",
            histogram: snapshot.tpotSeconds,
            to: &lines
        )
        if let memory = snapshot.memory {
            appendMemory(memory, to: &lines)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func escapeLabelValue(_ value: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(value.count)
        for char in value {
            switch char {
            case "\\": escaped.append("\\\\")
            case "\"": escaped.append("\\\"")
            case "\n": escaped.append("\\n")
            default: escaped.append(char)
            }
        }
        return escaped
    }

    static func formatDouble(_ value: Double) -> String? {
        guard value.isFinite else { return nil }
        return String(format: "%.6g", value)
    }

    static func appendHeader(name: String, type: String, help: String, to lines: inout [String]) {
        lines.append("# HELP \(name) \(help)")
        lines.append("# TYPE \(name) \(type)")
    }

    static func appendGauge(name: String, help: String, value: Double, to lines: inout [String]) {
        guard let formatted = formatDouble(value) else { return }
        appendHeader(name: name, type: "gauge", help: help, to: &lines)
        lines.append("\(name) \(formatted)")
    }

    static func appendCounter(name: String, help: String, value: Int, to lines: inout [String]) {
        appendHeader(name: name, type: "counter", help: help, to: &lines)
        lines.append("\(name) \(value)")
    }

    static func formatFullPrecisionDouble(_ value: Double) -> String? {
        guard value.isFinite else { return nil }
        return String(format: "%.3f", value)
    }
}
