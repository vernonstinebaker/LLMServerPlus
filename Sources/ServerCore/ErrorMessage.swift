import Foundation

/// Renders the most human-readable message available for an error.
///
/// `String(describing:)` on a thrown error produces the raw enum case
/// (e.g. `unsupportedModelType("muse_glimmer")`), which is opaque to API
/// clients. This prefers a `LocalizedError`'s `errorDescription` and falls
/// back to `String(describing:)` otherwise.
public func errorMessage(_ error: Error) -> String {
    if
        let localized = error as? LocalizedError,
        let description = localized.errorDescription,
        !description.isEmpty
    {
        return description
    }
    return String(describing: error)
}
