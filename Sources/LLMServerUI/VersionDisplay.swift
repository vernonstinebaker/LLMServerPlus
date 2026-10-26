import Foundation

/// Renders the build version as `YYYY-MM-DD (build <commit>)`.
public enum VersionDisplay {
    public static func compact(marketingVersion: String, commit: String) -> String {
        commit.isEmpty ? marketingVersion : "\(marketingVersion) (build \(commit))"
    }
}
