import Foundation

/// Heuristic ceiling on total cached model weights so a load cannot force
/// swap-bound decode. A configured wired limit caps what this process may
/// pin, so it is the whole budget; without one, a fraction of installed RAM
/// leaves headroom for the OS, KV caches, and activations. The estimate is a
/// policy bound, not a guarantee about resident memory.
public struct ModelResidencyBudget: Sendable, Equatable {
    public static let installedRAMHeadroomFraction = 0.85

    /// Fraction of the budget reserved for KV growth, prefill activation
    /// buffers, and the allocator's cached buffers when more than one model
    /// is resident. Weights-only admission otherwise lets a coexistence that
    /// "fits" starve an in-flight generation's KV growth and fail mid-stream
    /// at the wired ceiling. Bounded so huge budgets don't over-reserve.
    public static let workingSetReserveFraction = 0.15
    public static let workingSetReserveCapBytes: Int64 = 8 * 1_048_576 * 1_048_576

    public let limitBytes: Int64
    public let workingSetReserveBytes: Int64

    public static func resolve(installedRAMBytes: Int64?, wiredLimitMB: Int?) -> ModelResidencyBudget? {
        if let wiredLimitMB, wiredLimitMB > 0 {
            return ModelResidencyBudget(limitBytes: Int64(wiredLimitMB) * 1_048_576)
        }
        guard let installedRAMBytes, installedRAMBytes > 0 else { return nil }
        return ModelResidencyBudget(
            limitBytes: Int64(Double(installedRAMBytes) * installedRAMHeadroomFraction)
        )
    }

    init(limitBytes: Int64, workingSetReserveBytes: Int64? = nil) {
        self.limitBytes = limitBytes
        if let workingSetReserveBytes {
            self.workingSetReserveBytes = max(0, workingSetReserveBytes)
        } else {
            let derived = Int64(
                Double(limitBytes) * Self.workingSetReserveFraction
            )
            self.workingSetReserveBytes = min(derived, Self.workingSetReserveCapBytes)
        }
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
        // A lone model admits against the full wired limit — the reserve
        // exists to keep room for the working set beside *other* weights.
        let effectiveLimit = residentBytes > 0
            ? limitBytes - workingSetReserveBytes
            : limitBytes
        if candidateBytes + residentBytes <= effectiveLimit {
            return .fits
        }
        if candidateBytes <= limitBytes {
            return .fitsAfterEvicting(evictBytesNeeded: candidateBytes + residentBytes - effectiveLimit)
        }
        return .exceeds(byBytes: candidateBytes - limitBytes)
    }
}
