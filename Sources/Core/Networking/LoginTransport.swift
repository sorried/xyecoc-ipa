import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum LoginTransport {
    static func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await withReconnect {
            let config = URLSessionConfiguration.default
            config.urlCache = nil
            config.timeoutIntervalForRequest = 10
            config.timeoutIntervalForResource = 12
            var login = request
            login.timeoutInterval = config.timeoutIntervalForRequest
            let session = URLSession(configuration: config)
            defer { session.finishTasksAndInvalidate() }
            return try await session.data(for: login)
        }
    }

    // Only the password step may reconnect. Never replay a code or an API rejection.
    static func withReconnect<T>(_ attempt: () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        do {
            return try await attempt()
        } catch let error as URLError where error.code == .timedOut || error.code == .networkConnectionLost {
            try Task.checkCancellation()
            return try await attempt()
        }
    }
}
