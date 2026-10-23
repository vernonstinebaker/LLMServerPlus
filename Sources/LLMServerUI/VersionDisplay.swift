import Foundation

/// Renders the build version as "Date (commit)", with the date worded
/// according to the viewer's locale/region settings. The date is pinned to
/// UTC so a version string built anywhere displays as the same calendar day
/// everywhere — only the wording localizes.
public enum VersionDisplay {
    public static func formatted(
        marketingVersion: String,
        commit: String,
        locale: Locale = .current,
        calendar: Calendar = .current
    ) -> String {
        let date: String
        if let parsed = parseISO(marketingVersion) {
            var utcCalendar = calendar
            utcCalendar.timeZone = TimeZone(identifier: "UTC") ?? .current
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = utcCalendar
            formatter.timeZone = TimeZone(identifier: "UTC") ?? .current
            formatter.dateStyle = .long
            formatter.timeStyle = .none
            date = formatter.string(from: parsed)
        } else {
            date = marketingVersion
        }
        return commit.isEmpty ? date : "\(date) (\(commit))"
    }

    /// ISO "yyyy-MM-dd" at UTC midnight, or nil.
    private static func parseISO(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: value)
    }
}
