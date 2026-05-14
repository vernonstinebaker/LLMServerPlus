import Foundation
import MLX

final class StartupReservation: @unchecked Sendable {
    private var ticket: WiredMemoryTicket?

    func claim(_ ticket: WiredMemoryTicket) {
        self.ticket = ticket
    }

    var current: WiredMemoryTicket? {
        ticket
    }
}

public enum WiredMemoryIntegration {
    private static let reservation = StartupReservation()
    private static let inferencePolicy = WiredSumPolicy()

    public static func configureWiredLimit(megabytes: Int?) async {
        guard let megabytes, megabytes > 0 else { return }
        let bytes = Int64(megabytes) * 1024 * 1024
        let policy = WiredMaxPolicy()
        let ticket = WiredMemoryTicket(
            size: Int(bytes),
            policy: policy,
            manager: .shared,
            kind: .reservation
        )
        _ = await ticket.start()
        reservation.claim(ticket)
    }

    public static func wiredTicket(
        sizeBytes: Int64,
        policy: (any WiredMemoryPolicy)? = nil
    ) -> WiredMemoryTicket {
        WiredMemoryTicket(
            size: Int(sizeBytes),
            policy: policy ?? inferencePolicy,
            manager: .shared,
            kind: .active
        )
    }

    public static func inferenceTicket(
        weightsBytes: Int64,
        promptTokenCount: Int,
        maxTokens: Int,
        hasVisionInput: Bool
    ) -> WiredMemoryTicket? {
        let estimatedBytes = estimatedInferenceBytes(
            weightsBytes: weightsBytes,
            promptTokenCount: promptTokenCount,
            maxTokens: maxTokens,
            hasVisionInput: hasVisionInput
        )
        guard estimatedBytes > 0 else { return nil }
        return wiredTicket(sizeBytes: estimatedBytes)
    }

    static func estimatedInferenceBytes(
        weightsBytes: Int64,
        promptTokenCount: Int,
        maxTokens: Int,
        hasVisionInput: Bool
    ) -> Int64 {
        let tokenBudget = max(1, promptTokenCount + maxTokens)
        let perTokenBytes: Int64 = hasVisionInput ? 2 * 1024 * 1024 : 512 * 1024
        let workspaceFloor: Int64 = hasVisionInput ? 1024 * 1024 * 1024 : 256 * 1024 * 1024
        let kvAndWorkspace = max(workspaceFloor, Int64(tokenBudget) * perTokenBytes)
        let weightsAllowance = max(0, weightsBytes / 8)
        return max(64 * 1024 * 1024, weightsAllowance + kvAndWorkspace)
    }

    public static func releaseStartupReservation() async {
        guard let ticket = reservation.current else { return }
        _ = await ticket.end()
    }
}
