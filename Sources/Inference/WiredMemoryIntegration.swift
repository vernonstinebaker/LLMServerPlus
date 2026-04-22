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
        policy: any WiredMemoryPolicy = WiredMaxPolicy()
    ) -> WiredMemoryTicket {
        WiredMemoryTicket(
            size: Int(sizeBytes),
            policy: policy,
            manager: .shared,
            kind: .active
        )
    }

    public static func releaseStartupReservation() async {
        guard let ticket = reservation.current else { return }
        _ = await ticket.end()
    }
}
