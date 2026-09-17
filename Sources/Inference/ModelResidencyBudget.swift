import Foundation

/// Heuristic ceiling on total cached model weights so a load cannot force
/// swap-bound decode. A configured wired limit caps what this process may
/// pin, so it is the whole budget; without one, a fraction of installed RAM
/// leaves headroom for the OS, KV caches, and activations. The estimate is a
/// policy bound, not a guarantee about resident memory.
public struct ModelResidencyBudget: Sendable, Equatable {
    public static let installedRAMHeadroomFraction = 0.85

    public let limitBytes: Int64

    public static func resolve(installedRAMBytes: Int64?, wiredLimitMB: Int?) -> ModelResidencyBudget? {
        if let wiredLimitMB, wiredLimitMB > 0 {
            return ModelResidencyBudget(limitBytes: Int64(wiredLimitMB) * 1_048_576)
        }
        guard let installedRAMBytes, installedRAMBytes > 0 else { return nil }
        return ModelResidencyBudget(
            limitBytes: Int64(Double(installedRAMBytes) * installedRAMHeadroomFraction)
        )
    }

    /// Outcome of admitting a candidate model alongside current residents.
    public enum Admission: Equatable {
        /// Fits with everything resident.
        case fits
        /// Fits if this many bytes of residents are evicted first.
        case fitsAfterEvicting(evictBytesNeeded: Int64)
        /// Cannot fit even with all residents evicted.
        case exceeds(byBytes: Int64)
    }

    public func admit(candidateBytes: Int64, residentBytes: Int64) -> Admission {
        if candidateBytes + residentBytes <= limitBytes {
            return .fits
        }
        if candidateBytes <= limitBytes {
            return .fitsAfterEvicting(evictBytesNeeded: candidateBytes + residentBytes - limitBytes)
        }
        return .exceeds(byBytes: candidateBytes - limitBytes)
    }
}
