import Foundation
import LLMServerModels
import NIOHTTP1

struct MetricsHandler: Sendable {
    static let prometheusContentType = "text/plain; version=0.0.4; charset=utf-8"

    private let metricsProvider: @Sendable () async -> LocalMetricsSnapshot
    private let processStartTime: Double
    private let version: String

    init(
        metricsProvider: @escaping @Sendable () async -> LocalMetricsSnapshot,
        processStartTime: Double,
        version: String = LLMServerIdentity.version
    ) {
        self.metricsProvider = metricsProvider
        self.processStartTime = processStartTime
        self.version = version
    }

    func handleMetrics() async -> (HTTPResponseStatus, String) {
        let snapshot = await metricsProvider().with(processStartTimeSeconds: processStartTime)
        return (.ok, PrometheusFormatter.format(snapshot, version: version))
    }

    func handleHealth() async -> (HTTPResponseStatus, String) {
        let snapshot = await metricsProvider()
        let loadedModels = snapshot.residentModels
            .filter { $0.state == .ready }
            .map(\.model)
            .sorted()
        let response = HealthResponse(
            version: version,
            uptimeSeconds: Date().timeIntervalSince1970 - processStartTime,
            loadedModels: loadedModels,
            queueStatus: snapshot.queueStatus
        )
        guard let json = try? JSONCoding.encodeString(response) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }
}
