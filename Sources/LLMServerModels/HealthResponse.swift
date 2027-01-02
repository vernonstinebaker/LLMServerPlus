import Foundation

public struct HealthResponse: Codable, Sendable, Equatable {
    public let status: String
    public let name: String
    public let version: String
    public let uptimeSeconds: Double
    public let loadedModels: [String]
    public let activeSlots: Int
    public let slotCapacity: Int
    public let queueDepth: Int
    public let queueCapacity: Int

    private enum CodingKeys: String, CodingKey {
        case status
        case name
        case version
        case uptimeSeconds = "uptime_seconds"
        case loadedModels = "loaded_models"
        case activeSlots = "active_slots"
        case slotCapacity = "slot_capacity"
        case queueDepth = "queue_depth"
        case queueCapacity = "queue_capacity"
    }

    public init(
        status: String = "healthy",
        name: String = "llmserverplus",
        version: String,
        uptimeSeconds: Double,
        loadedModels: [String],
        queueStatus: QueueStatusSnapshot
    ) {
        self.status = status
        self.name = name
        self.version = version
        self.uptimeSeconds = max(0, uptimeSeconds)
        self.loadedModels = loadedModels
        activeSlots = queueStatus.activeSlots
        slotCapacity = queueStatus.slotCapacity
        queueDepth = queueStatus.queueDepth
        queueCapacity = queueStatus.queueCapacity
    }
}
