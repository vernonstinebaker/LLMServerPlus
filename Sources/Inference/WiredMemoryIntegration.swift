import Foundation
import MLX

public enum WiredMemoryIntegration {
    // periphery:ignore
    private nonisolated(unsafe) static var ticket: WiredMemoryTicket?

    public static func configureWiredLimit(megabytes: Int?) async -> Int? {
        guard let bytes = limitBytes(forMegabytes: megabytes) else { return nil }
        let policy = WiredMaxPolicy()
        let t = WiredMemoryTicket(
            size: bytes,
            policy: policy,
            manager: .shared,
            kind: .reservation
        )
        _ = await t.start()
        ticket = t
        return megabytes
    }

    public static func limitBytes(forMegabytes megabytes: Int?) -> Int? {
        guard let megabytes, megabytes > 0 else { return nil }
        return megabytes * 1024 * 1024
    }
}
