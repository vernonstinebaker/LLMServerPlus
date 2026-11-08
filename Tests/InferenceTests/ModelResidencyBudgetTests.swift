import Foundation
@testable import Inference
import Testing

struct ModelResidencyBudgetTests {
    private let gib: Int64 = 1_048_576 * 1_048_576

    @Test("a wired limit caps the budget exactly")
    func wiredLimitCapsBudget() {
        let budget = ModelResidencyBudget.resolve(installedRAMBytes: 64 * gib, wiredLimitMB: 40960)
        #expect(budget == ModelResidencyBudget(limitBytes: 40960 * 1_048_576))
    }

    @Test("without a wired limit the budget is installed RAM minus headroom")
    func ramHeadroomBudget() {
        let budget = ModelResidencyBudget.resolve(installedRAMBytes: 64 * gib, wiredLimitMB: nil)
        #expect(budget == ModelResidencyBudget(limitBytes: Int64(64.0 * 0.85 * Double(gib))))
    }

    @Test("unknown RAM and non-positive wired limits disable the budget")
    func disabledBudgets() {
        #expect(ModelResidencyBudget.resolve(installedRAMBytes: nil, wiredLimitMB: nil) == nil)
        #expect(ModelResidencyBudget.resolve(installedRAMBytes: 0, wiredLimitMB: nil) == nil)
        #expect(ModelResidencyBudget.resolve(installedRAMBytes: nil, wiredLimitMB: 0) == nil)
        #expect(ModelResidencyBudget.resolve(installedRAMBytes: nil, wiredLimitMB: -5) == nil)
    }

    @Test("admission fits when the projection is under, at, and just over are distinguished")
    func admissionDecisions() {
        let budget = ModelResidencyBudget(limitBytes: 100, workingSetReserveBytes: 0)

        #expect(budget.admit(candidateBytes: 60, residentBytes: 40) == .fits, "at the limit fits")
        #expect(budget.admit(candidateBytes: 10, residentBytes: 40) == .fits)

        #expect(
            budget.admit(candidateBytes: 70, residentBytes: 40)
                == .fitsAfterEvicting(evictBytesNeeded: 10),
            "over the limit evicts the difference"
        )

        #expect(budget.admit(candidateBytes: 140, residentBytes: 40) == .exceeds(byBytes: 40))
        #expect(budget.admit(candidateBytes: 101, residentBytes: 0) == .exceeds(byBytes: 1))
    }
}

extension ModelResidencyBudgetTests {
    @Test("a working-set reserve constrains coexistence but not a lone model")
    func workingSetReserveConstrainsCoexistence() {
        // 100-byte limit, 30-byte reserve: a lone model admits against the
        // full limit; coexistence admits only below limit - reserve.
        let budget = ModelResidencyBudget(limitBytes: 100, workingSetReserveBytes: 30)

        #expect(
            budget.admit(candidateBytes: 90, residentBytes: 0) == .fits,
            "a lone model uses the full wired limit"
        )
        #expect(
            budget.admit(candidateBytes: 60, residentBytes: 10) == .fits,
            "coexistence at or under limit - reserve fits"
        )
        #expect(
            budget.admit(candidateBytes: 65, residentBytes: 10)
                == .fitsAfterEvicting(evictBytesNeeded: 5),
            "coexistence over limit - reserve evicts the difference"
        )
        #expect(
            budget.admit(candidateBytes: 140, residentBytes: 10) == .exceeds(byBytes: 40),
            "cannot fit even with all residents evicted"
        )
    }

    @Test("zero reserve preserves the weights-only behavior")
    func zeroReservePreservesOldBehavior() {
        let budget = ModelResidencyBudget(limitBytes: 100, workingSetReserveBytes: 0)
        #expect(budget.admit(candidateBytes: 60, residentBytes: 40) == .fits)
        #expect(budget.admit(candidateBytes: 70, residentBytes: 40) == .fitsAfterEvicting(evictBytesNeeded: 10))
    }

    @Test("resolve derives the reserve as a bounded fraction of the limit")
    func resolveDerivesBoundedReserve() throws {
        // 40 GiB wired -> 15% = 6 GiB.
        let budget = ModelResidencyBudget.resolve(installedRAMBytes: 64 * gib, wiredLimitMB: 40960)
        #expect(budget?.workingSetReserveBytes == Int64(0.15 * 40960.0 * 1_048_576.0))
        // The reserve never exceeds its cap (8 GiB).
        let big = try #require(
            ModelResidencyBudget.resolve(installedRAMBytes: 256 * gib, wiredLimitMB: 122_880)
        )
        #expect(big.workingSetReserveBytes <= 8 * gib)
    }
}
