import Foundation

struct HistoryEntry: Identifiable, Equatable {
    var url: URL
    var title: String
    var host: String
    var visitCount: Int
    var lastVisited: Date

    var id: String { url.absoluteString }
}

struct HistoryMatch: Identifiable, Equatable {
    var url: URL
    var title: String
    var host: String
    var detail: String

    var id: String { url.absoluteString }
}

struct ShortcutTile: Equatable {
    var url: URL
    var title: String
    var host: String
    var pinned: Bool

    var monogram: String {
        var source = host
        if source.hasPrefix("www.") {
            source.removeFirst(4)
        }
        let character = source.first(where: { $0.isLetter || $0.isNumber }) ?? "?"
        return String(character).uppercased()
    }
}

/// Commands the staged new-tab page posts through the existing `dormouse` handler.
enum StartPageCommand {
    static let open = "__dormouse_open__:"
    static let pin = "__dormouse_pin__:"
    static let unpin = "__dormouse_unpin__:"
    static let hide = "__dormouse_hide__:"
}

/// Visit log for this launch only.
///
/// Caps are deliberate: 400 unique pages, no disk, no bodies, no favicons.
/// Private tabs never enter the list. Quit drops the process and the log with it.
/// Explicit pins live in `BrowserPreferences`, not here.
@MainActor
final class SessionHistory: ObservableObject {
    static let shared = SessionHistory()

    nonisolated static let pageCap = 400
    nonisolated static let tileCap = 8
    nonisolated static let suggestionCap = 6

    @Published private(set) var entries: [HistoryEntry] = []

    /// Hosts removed from the new-tab row for this launch.
    private var hiddenHosts: Set<String> = []
    /// Last tile URL list that was announced. Unchanged rankings skip a script injection.
    private var announcedTileSignature: [String] = []

    func record(url: URL, title: String, isPrivate: Bool) {
        guard !isPrivate else { return }
        guard let normalized = Self.normalize(url) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = normalized.host ?? ""
        let displayTitle = String((trimmed.isEmpty ? host : trimmed).prefix(300))
        var next = entries
        if let index = next.firstIndex(where: { $0.url.absoluteString == normalized.absoluteString }) {
            var entry = next.remove(at: index)
            entry.visitCount += 1
            entry.lastVisited = Date()
            if !trimmed.isEmpty {
                entry.title = displayTitle
            }
            next.insert(entry, at: 0)
        } else {
            next.insert(
                HistoryEntry(
                    url: normalized,
                    title: displayTitle,
                    host: host,
                    visitCount: 1,
                    lastVisited: Date()
                ),
                at: 0
            )
            if next.count > Self.pageCap {
                next.removeLast(next.count - Self.pageCap)
            }
        }
        entries = next
        announceTileChangeIfNeeded()
    }

    func remove(url: URL) {
        guard let normalized = Self.normalize(url) else { return }
        let next = entries.filter { $0.url.absoluteString != normalized.absoluteString }
        guard next.count != entries.count else { return }
        entries = next
        announceTileChangeIfNeeded()
    }

    /// Drops the visit log and session hides. Pins are a preference and stay.
    func clear() {
        guard !entries.isEmpty || !hiddenHosts.isEmpty else { return }
        entries = []
        hiddenHosts = []
        announceTileChangeIfNeeded()
    }

    func hide(host: String) {
        let key = host.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.count <= 253 else { return }
        guard !key.contains("/"), !key.contains(" "), !key.contains("\\"), !key.contains(":") else { return }
        guard hiddenHosts.insert(key).inserted else { return }
        announceTileChangeIfNeeded()
    }

    func title(for url: URL) -> String? {
        guard let normalized = Self.normalize(url) else { return nil }
        return entries.first(where: { $0.url.absoluteString == normalized.absoluteString })?.title
    }

    func suggestions(matching query: String, limit: Int = suggestionCap) -> [HistoryMatch] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        let ranked = entries.compactMap { entry -> (HistoryEntry, Int)? in
            let title = entry.title.lowercased()
            let host = entry.host.lowercased()
            let path = entry.url.path.lowercased()
            let absolute = entry.url.absoluteString.lowercased()
            var score = 0
            if host.hasPrefix(needle) {
                score += 120
            } else if host.contains(needle) {
                score += 70
            }
            if title.hasPrefix(needle) {
                score += 90
            } else if title.contains(needle) {
                score += 50
            }
            if path.contains(needle) {
                score += 30
            } else if absolute.contains(needle) {
                score += 20
            }
            guard score > 0 else { return nil }
            score += min(entry.visitCount, 20)
            return (entry, score)
        }
        .sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            return lhs.0.lastVisited > rhs.0.lastVisited
        }
        return ranked.prefix(limit).map { entry, _ in
            HistoryMatch(
                url: entry.url,
                title: entry.title,
                host: entry.host,
                detail: Self.detail(for: entry.url)
            )
        }
    }

    /// Pins first, then the busiest hosts this launch. At most `tileCap` tiles.
    func shortcutTiles(pins: [PinnedShortcut]) -> [ShortcutTile] {
        var tiles: [ShortcutTile] = []
        var usedHosts = Set<String>()
        for pin in pins.prefix(Self.tileCap) {
            guard let url = URL(string: pin.url), let normalized = Self.normalize(url) else { continue }
            let host = normalized.host ?? ""
            let title = pin.title.isEmpty ? (host.isEmpty ? normalized.absoluteString : host) : pin.title
            tiles.append(ShortcutTile(url: normalized, title: title, host: host, pinned: true))
            if !host.isEmpty {
                usedHosts.insert(host)
            }
        }
        guard tiles.count < Self.tileCap else { return tiles }

        let grouped = Dictionary(grouping: entries, by: \.host)
        var ranked: [(String, Int, HistoryEntry)] = []
        ranked.reserveCapacity(grouped.count)
        for (host, rows) in grouped {
            guard !host.isEmpty, !usedHosts.contains(host), !hiddenHosts.contains(host) else { continue }
            let visits = rows.reduce(0) { $0 + $1.visitCount }
            guard let latest = rows.max(by: { $0.lastVisited < $1.lastVisited }) else { continue }
            ranked.append((host, visits, latest))
        }
        ranked.sort { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            return lhs.2.lastVisited > rhs.2.lastVisited
        }
        for item in ranked {
            if tiles.count >= Self.tileCap { break }
            tiles.append(
                ShortcutTile(
                    url: item.2.url,
                    title: item.2.title,
                    host: item.0,
                    pinned: false
                )
            )
        }
        return tiles
    }

    static func shortcutScript(for tiles: [ShortcutTile], canPin: Bool) -> String {
        let objects: [[String: Any]] = tiles.map { tile in
            [
                "url": tile.url.absoluteString,
                "title": tile.title,
                "host": tile.host,
                "pinned": tile.pinned,
                "monogram": tile.monogram,
                "canPin": canPin && !tile.pinned,
            ]
        }
        let data = (try? JSONSerialization.data(withJSONObject: objects)) ?? Data("[]".utf8)
        var json = String(decoding: data, as: UTF8.self)
        json = json.replacingOccurrences(of: "\u{2028}", with: "\\u2028")
        json = json.replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        return """
        if (typeof window.dormouseRenderShortcuts === "function") {
          window.dormouseRenderShortcuts(\(json));
        }
        """
    }

    /// http(s) only. Drops fragments, credentials, and common click-tracking parameters.
    static func normalize(_ url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let scheme = components.scheme?.lowercased() ?? ""
        guard scheme == "http" || scheme == "https" else { return nil }
        if components.user != nil || components.password != nil { return nil }
        guard let host = components.host?.lowercased(), !host.isEmpty else { return nil }
        components.scheme = scheme
        components.host = host
        components.fragment = nil
        components.user = nil
        components.password = nil
        if components.path.isEmpty || components.path == "/" {
            components.path = ""
        }
        if let items = components.queryItems, !items.isEmpty {
            let kept = items.filter { !isTrackingParameter($0.name) }
            components.queryItems = kept.isEmpty ? nil : kept
        }
        guard let normalized = components.url else { return nil }
        if normalized.absoluteString.count > 2048 { return nil }
        return normalized
    }

    private static func isTrackingParameter(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasPrefix("utm_") { return true }
        switch lower {
        case "fbclid", "gclid", "gbraid", "wbraid", "dclid", "msclkid",
             "mc_cid", "mc_eid", "igshid", "yclid", "_ga", "twclid",
             "ttclid", "li_fat_id", "scid", "epik", "srsltid", "vero_id":
            return true
        default:
            return false
        }
    }

    private static func detail(for url: URL) -> String {
        let host = url.host ?? ""
        var path = url.path
        if path == "/" { path = "" }
        if let query = url.query, !query.isEmpty {
            path += "?\(query)"
        }
        if path.isEmpty { return host }
        return host + path
    }

    /// Keeps the "tiles changed" snapshot aligned with pins so the next visit
    /// does not inject the new-tab page again for a change we already applied.
    func noteShortcutPreferencesChanged() {
        announcedTileSignature = shortcutTiles(pins: BrowserPreferences.shared.pinnedShortcuts)
            .map(\.url.absoluteString)
    }

    private func announceTileChangeIfNeeded() {
        let signature = shortcutTiles(pins: BrowserPreferences.shared.pinnedShortcuts)
            .map(\.url.absoluteString)
        guard signature != announcedTileSignature else { return }
        announcedTileSignature = signature
        Self.postShortcutsChanged()
    }

    static func postShortcutsChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .dormouseShortcutsChanged, object: nil)
        }
    }
}
