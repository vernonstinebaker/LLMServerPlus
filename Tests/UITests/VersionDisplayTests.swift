import Foundation
@testable import LLMServerUI
import Testing

@Suite("VersionDisplay")
struct VersionDisplayTests {
    @Test("formats the build date according to the locale")
    func localeFormatting() {
        let en = VersionDisplay.formatted(
            marketingVersion: "2026-10-23", commit: "08cd238", locale: Locale(identifier: "en_US")
        )
        #expect(en == "October 23, 2026 (08cd238)")

        let de = VersionDisplay.formatted(
            marketingVersion: "2026-10-23", commit: "08cd238", locale: Locale(identifier: "de_DE")
        )
        #expect(de == "23. Oktober 2026 (08cd238)")

        let jp = VersionDisplay.formatted(
            marketingVersion: "2026-10-23", commit: "08cd238", locale: Locale(identifier: "ja_JP")
        )
        #expect(jp == "2026年10月23日 (08cd238)")
    }

    @Test("displayed date is independent of the device time zone")
    func timeZoneStability() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try #require(TimeZone(identifier: "UTC"))
        var la = Calendar(identifier: .gregorian)
        la.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))

        let inUTC = VersionDisplay.formatted(
            marketingVersion: "2026-10-23", commit: "08cd238",
            locale: Locale(identifier: "en_US"), calendar: utc
        )
        let inLA = VersionDisplay.formatted(
            marketingVersion: "2026-10-23", commit: "08cd238",
            locale: Locale(identifier: "en_US"), calendar: la
        )
        #expect(inUTC == inLA)
        #expect(inUTC == "October 23, 2026 (08cd238)")
    }

    @Test("unparseable version falls back to the raw string")
    func fallback() {
        let out = VersionDisplay.formatted(
            marketingVersion: "1.0", commit: "abc1234", locale: Locale(identifier: "en_US")
        )
        #expect(out == "1.0 (abc1234)")
    }

    @Test("empty commit omits the parentheses")
    func emptyCommit() {
        let out = VersionDisplay.formatted(
            marketingVersion: "2026-10-23", commit: "", locale: Locale(identifier: "en_US")
        )
        #expect(out == "October 23, 2026")
    }
}
