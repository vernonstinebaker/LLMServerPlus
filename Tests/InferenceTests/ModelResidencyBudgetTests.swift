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
        let budget = ModelResidencyBudget(limitBytes: 100)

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
