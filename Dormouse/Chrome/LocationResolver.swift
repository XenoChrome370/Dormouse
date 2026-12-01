import Foundation

/// Unified location-bar resolver: bangs → URL → search.
enum LocationResolver {
    static var searchTemplate: String {
        let raw = UserDefaults.standard.string(forKey: "dormouse.searchEngine")
            ?? SearchEngine.duckduckgo.rawValue
        return (SearchEngine(rawValue: raw) ?? .duckduckgo).template
    }

    enum Destination: Equatable {
        case startPage
        case url(URL)
    }

    static func resolve(_ raw: String) -> Destination {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || isInternalNewTab(trimmed) {
            return .startPage
        }

        // Bangs are the only queries that need the Rust bridge.
        if trimmed.hasPrefix("!"),
           let bangURL = RustBridge.resolveBang(trimmed),
           let url = URL(string: bangURL)
        {
            return .url(url)
        }

        if looksLikeURL(trimmed) {
            if trimmed.contains("://"), let url = URL(string: trimmed) {
                return .url(url)
            }
            if let url = URL(string: "https://\(trimmed)") {
                return .url(url)
            }
        }

        let encoded = percentEncodeQuery(trimmed)
        let filled = searchTemplate.replacingOccurrences(of: "{}", with: encoded)
        if let url = URL(string: filled) {
            return .url(url)
        }
        // Last resort: still try to open something rather than crash.
        return .startPage
    }

    /// Never hand custom schemes to Launch Services / the location bar.
    /// Idle omnibox matches Chrome: omit default `https://` noise, keep the rest intact.
    static func displayString(for url: URL?) -> String {
        let parts = displayParts(for: url)
        return parts.host + parts.path
    }

    /// Chrome dims the path while keeping the host readable.
    static func displayParts(for url: URL?) -> (host: String, path: String) {
        guard let url else { return ("", "") }
        if url.scheme == "about" { return ("", "") }

        var host = url.host ?? ""
        if let port = url.port {
            host += ":\(port)"
        }
        if host.isEmpty {
            var text = url.absoluteString
            if text.hasPrefix("https://") {
                text.removeFirst("https://".count)
            } else if text.hasPrefix("http://") {
                text.removeFirst("http://".count)
            }
            return (text, "")
        }

        var path = url.path
        if path == "/" { path = "" }
        if let query = url.query, !query.isEmpty {
            path += "?\(query)"
        }
        if let fragment = url.fragment, !fragment.isEmpty {
            path += "#\(fragment)"
        }
        return (host, path)
    }

    /// Focused omnibox shows the full URL so copy/paste stays accurate.
    static func editingString(for url: URL?) -> String {
        guard let url else { return "" }
        if url.scheme == "about" { return "" }
        return url.absoluteString
    }

    private static func isInternalNewTab(_ s: String) -> Bool {
        let lower = s.lowercased()
        return lower == "about:blank"
            || lower == "about:newtab"
            || lower.hasPrefix("dormouse:")
    }

    private static func looksLikeURL(_ s: String) -> Bool {
        if s.contains(" ") { return false }
        if s.contains("://") { return true }

        let lower = s.lowercased()
        if lower == "localhost" || lower.hasPrefix("localhost:") || lower.hasPrefix("localhost/") {
            return true
        }
        if lower.hasPrefix("127.0.0.1") || lower.hasPrefix("[::1]") {
            return true
        }

        let hostPart = s.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? s
        let host = hostPart.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? hostPart
        if host.hasPrefix(".") || host.hasSuffix(".") || !host.contains(".") {
            return false
        }

        // Require a plausible TLD (letters) so "3.14" / "README.md" become searches.
        let labels = host.split(separator: ".")
        guard labels.count >= 2,
              let tld = labels.last,
              tld.count >= 2,
              tld.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) })
        else {
            return false
        }
        return true
    }

    /// Match bang encoding: encode `&`, `+`, `=`, `?`, spaces, etc.
    private static func percentEncodeQuery(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
