import Foundation
import MLX

public enum WiredMemoryIntegration {
    // periphery:ignore
    private nonisolated(unsafe) static var ticket: WiredMemoryTicket?

    public static func configureWiredLimit(megabytes: Int?) async {
        guard let megabytes, megabytes > 0 else { return }
        let bytes = Int64(megabytes) * 1024 * 1024
        let policy = WiredMaxPolicy()
        let t = WiredMemoryTicket(
            size: Int(bytes),
            policy: policy,
            manager: .shared,
            kind: .reservation
        )
        _ = await t.start()
        ticket = t
    }
}
