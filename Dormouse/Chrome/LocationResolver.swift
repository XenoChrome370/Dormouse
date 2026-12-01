import Foundation

/// Unified location-bar resolver: bangs → URL → search.
enum LocationResolver {
    static let defaultSearchTemplate = "https://duckduckgo.com/?q={}"

    static func resolve(_ raw: String) -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return URL(string: "dormouse://newtab")!
        }

        if let bangURL = RustBridge.resolveBang(trimmed), let url = URL(string: bangURL) {
            return url
        }

        if looksLikeURL(trimmed) {
            if trimmed.contains("://"), let url = URL(string: trimmed) {
                return url
            }
            if let url = URL(string: "https://\(trimmed)") {
                return url
            }
        }

        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
        return URL(string: defaultSearchTemplate.replacingOccurrences(of: "{}", with: encoded))!
    }

    private static func looksLikeURL(_ s: String) -> Bool {
        if s.contains(" ") { return false }
        if s.contains("://") { return true }
        if s.hasPrefix("localhost") { return true }
        // host.tld heuristic
        let parts = s.split(separator: "/")
        guard let host = parts.first else { return false }
        return host.contains(".") && !host.hasPrefix(".")
    }
}
