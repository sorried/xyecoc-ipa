// Run with swiftc Sources/Core/Networking/LoginTransport.swift Sources/Core/Security/MailContentPolicy.swift Sources/Core/Models.swift Sources/Core/Repository/AuthRepository.swift Tests/AuthFlow.swift -o /tmp/auth && /tmp/auth
import Foundation

enum AppLanguage { static let currentCode = "ru" }

final class ApiClient {
    static let shared = ApiClient()
    var replies: [ApiResponse] = []
    var requests: [RequestPayload] = []

    func request(_ payload: RequestPayload) async -> ApiResponse {
        requests.append(payload)
        return replies.removeFirst()
    }
}

final class KeychainManager {
    static let shared = KeychainManager()
    var writable = true
    var token: String?
    var active: String?

    func upsertAccount(email: String, token: String) -> Bool {
        guard writable else { return false }
        self.token = token
        return true
    }

    func setActiveEmail(_ email: String) -> Bool {
        active = email
        return true
    }

    func replaceActiveToken(_ expiredToken: String, with token: String) -> Bool {
        guard self.token == expiredToken else { return false }
        self.token = token
        return true
    }
}

@main
struct AuthFlow {
    static func main() async throws {
        var attempts = 0
        let result = try await LoginTransport.withReconnect {
            attempts += 1
            if attempts == 1 { throw URLError(.networkConnectionLost) }
            return 2
        }
        precondition(result == 2 && attempts == 2)
        for code: URLError.Code in [.timedOut, .cancelled, .notConnectedToInternet, .serverCertificateUntrusted] {
            attempts = 0
            do {
                try await LoginTransport.withReconnect { () async throws -> Void in
                    attempts += 1
                    throw URLError(code)
                }
                preconditionFailure("Expected a network failure")
            } catch let error as URLError {
                precondition(error.code == code && attempts == (code == .timedOut ? 2 : 1))
            }
        }
        attempts = 0
        let denial = try await LoginTransport.withReconnect {
            attempts += 1
            return ApiResponse.failure("invalid credentials")
        }
        precondition(attempts == 1 && !denial.isSuccess())

        let api = ApiClient()
        let store = KeychainManager()
        let repo = AuthRepository(api: api, keychain: store)
        let email = "test@example.com"
        api.replies = [
            ApiResponse(status: 2), .failure("invalid code"),
            ApiResponse(status: 1, data: .string("ok")),
            ApiResponse(status: 1, data: .object(["token": .string("session")]))
        ]
        let challenge = await repo.login(email: email, password: "pass")
        precondition(challenge.status == 2 && store.active == nil)
        let rejected = await repo.verify2fa(email: email, password: "pass", code: "111111")
        precondition(!rejected.isSuccess() && store.active == nil && api.requests.count == 2)
        let verified = await repo.verify2fa(email: email, password: "pass", code: "012345")
        precondition(verified.isSuccess() && store.token == "session" && store.active == email)
        precondition(api.requests.map(\.action) == ["authorization", "2fa-check", "2fa-check", "authorization"])
        precondition(api.requests[2].data == .object([
            "email": .string(email), "password": .string("pass"), "secret": .string("n/a"),
            "code": .string("012345"), "remove_auth": .bool(false)
        ]))

        api.replies = [ApiResponse(status: 1), ApiResponse(status: 1, data: .string("new"))]
        let missing = await repo.login(email: email, password: "pass")
        precondition(!missing.isSuccess() && store.token == "session")
        store.writable = false
        let failed = await repo.login(email: email, password: "pass")
        precondition(!failed.isSuccess() && store.token == "session")
        store.writable = true
        api.replies = [ApiResponse(status: 1, data: .string("stale")), ApiResponse(status: 1, data: .string("fresh"))]
        let stale = await repo.refreshToken("previous-session")
        precondition(!stale.isSuccess() && store.token == "session")
        let fresh = await repo.refreshToken("session")
        precondition(fresh.isSuccess() && store.token == "fresh")

        precondition(ApiResponse.failure("offline").mailError == "offline")
        precondition(ApiResponse(status: nil, error: "expired").mailError == "expired")
        precondition(ApiResponse(status: nil).mailError == nil)
        let policy = MailContentPolicy.contentSecurityPolicy(blockRemoteImages: true)
        precondition(policy.contains("default-src 'none'"))
        precondition(policy.hasSuffix("img-src data: https://cdn.xyecoc.com"))
        precondition(MailContentPolicy.contentSecurityPolicy(blockRemoteImages: false).hasSuffix("img-src data: https:"))
        for link in ["https://example.com", "mailto:test@example.com",
                     "mailto:user+tag@example.com?subject=Hello%20there"] {
            precondition(MailContentPolicy.allowsExternalLink(URL(string: link)!), "Unexpected link policy for \(link)")
        }
        for link in ["mailto:", "mailto:?subject=Hello", "mailto://example.com/user",
                     "file:///tmp/test", "custom:example", "https://user@example.com", "about:blank"] {
            precondition(!MailContentPolicy.allowsExternalLink(URL(string: link)!), "Unexpected link policy for \(link)")
        }
        print("Auth, mail responses and content policy passed")
    }
}
