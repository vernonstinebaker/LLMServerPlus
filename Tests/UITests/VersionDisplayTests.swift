import Foundation
@testable import LLMServerUI
import Testing

@Suite("VersionDisplay")
struct VersionDisplayTests {
    @Test("renders the ISO date with the build commit")
    func compactVersion() {
        #expect(
            VersionDisplay.compact(marketingVersion: "2026-10-23", commit: "6becf71")
                == "2026-10-23 (build 6becf71)"
        )
    }

    @Test("unparseable marketing versions are shown as-is")
    func fallback() {
        #expect(
            VersionDisplay.compact(marketingVersion: "1.0", commit: "abc1234")
                == "1.0 (build abc1234)"
        )
    }

    @Test("an empty commit omits the build suffix")
    func emptyCommit() {
        #expect(VersionDisplay.compact(marketingVersion: "2026-10-23", commit: "") == "2026-10-23")
    }
}
