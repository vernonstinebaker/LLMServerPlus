import Foundation

public extension URLSession {
    static func makePooledSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 20
        config.timeoutIntervalForRequest = 120
        config.httpShouldUsePipelining = true
        return URLSession(configuration: config)
    }
}
