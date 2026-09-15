import NIOHTTP1

enum HTTPConnectionPolicy {
    static func shouldClose(
        version: HTTPVersion,
        requestConnectionHeader: String?,
        forceClose: Bool = false
    ) -> Bool {
        if forceClose {
            return true
        }
        let tokens = (requestConnectionHeader ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        if tokens.contains("close") {
            return true
        }
        if tokens.contains("keep-alive") {
            return false
        }
        return version.major == 1 && version.minor == 0
    }
}
