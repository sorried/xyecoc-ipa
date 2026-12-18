import Foundation

enum MailContentPolicy {
    static func contentSecurityPolicy(blockRemoteImages: Bool) -> String {
        let images = blockRemoteImages ? "data: https://cdn.xyecoc.com" : "data: https:"
        return [
            "default-src 'none'", "base-uri 'none'", "form-action 'none'",
            "style-src 'unsafe-inline'", "img-src \(images)"
        ].joined(separator: "; ")
    }

    static func allowsExternalLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        switch scheme {
        case "http", "https":
            return url.host?.isEmpty == false && url.user == nil && url.password == nil
        case "mailto":
            // Darwin URL.path may be empty for non-hierarchical mailto URLs.
            guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  parts.host == nil else { return false }
            return !parts.path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default:
            return false
        }
    }
}
