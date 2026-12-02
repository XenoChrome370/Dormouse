import Combine
import Foundation
import SwiftUI

struct PinnedShortcut: Codable, Equatable, Identifiable {
    var url: String
    var title: String

    var id: String { url }
}

enum SearchEngine: String, CaseIterable, Identifiable {
    case google
    case bing
    case duckduckgo
    case startpage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .google: return "Google"
        case .bing: return "Bing"
        case .duckduckgo: return "DuckDuckGo"
        case .startpage: return "Startpage"
        }
    }

    var subtitle: String {
        switch self {
        case .google: return "Web search"
        case .bing: return "Microsoft Search"
        case .duckduckgo: return "Instant answers"
        case .startpage: return "Google results"
        }
    }

    var template: String {
        switch self {
        case .duckduckgo: return "https://duckduckgo.com/?q={}"
        case .google: return "https://www.google.com/search?q={}"
        case .bing: return "https://www.bing.com/search?q={}"
        case .startpage: return "https://www.startpage.com/sp/search?query={}"
        }
    }
}

/// Lightweight prefs. Switches stay in UserDefaults. Favorites are a file
/// under Application Support so they survive apart from the visit log.
@MainActor
final class BrowserPreferences: ObservableObject {
    static let shared = BrowserPreferences()

    /// Safety cap for the favorites file. The bar itself scrolls nothing; extra
    /// sites fold into the overflow menu.
    static let favoriteCap = 200

    /// `Application Support/Dormouse`. A sandboxed launch resolves this inside the container.
    static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dormouse", isDirectory: true)
    }

    private static var favoritesFile: URL {
        supportDirectory.appendingPathComponent("favorites.json")
    }

    private enum Keys {
        static let searchEngine = "dormouse.searchEngine"
        static let useVerticalTabs = "dormouse.useVerticalTabs"
        static let lazyLoadBackgroundTabs = "dormouse.lazyLoadBackgroundTabs"
        /// One-time flip. Older builds stored the unload switch as on.
        static let keepBackgroundTabs = "dormouse.keepBackgroundTabs"
        static let blockAds = "dormouse.blockAds"
        static let pinnedShortcuts = "dormouse.pinnedShortcuts"
    }

    @Published var searchEngine: SearchEngine {
        didSet { UserDefaults.standard.set(searchEngine.rawValue, forKey: Keys.searchEngine) }
    }

    @Published var useVerticalTabs: Bool {
        didSet { UserDefaults.standard.set(useVerticalTabs, forKey: Keys.useVerticalTabs) }
    }

    /// Release WKWebViews for tabs that stay in the background. Default off,
    /// so switching tabs does not reload the page.
    @Published var lazyLoadBackgroundTabs: Bool {
        didSet {
            guard lazyLoadBackgroundTabs != oldValue else { return }
            UserDefaults.standard.set(lazyLoadBackgroundTabs, forKey: Keys.lazyLoadBackgroundTabs)
        }
    }

    /// Native `WKContentRuleList` ad blocking. Default on. Fewer ad requests, no page script.
    @Published var blockAds: Bool {
        didSet {
            guard blockAds != oldValue else { return }
            UserDefaults.standard.set(blockAds, forKey: Keys.blockAds)
            ContentRuleStore.shared.noteBlockingChanged()
        }
    }

    /// Saved favorites, in bar order. Visits never write this list.
    @Published var pinnedShortcuts: [PinnedShortcut] {
        didSet {
            guard pinnedShortcuts != oldValue else { return }
            persistPins()
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: Keys.searchEngine),
           let engine = SearchEngine(rawValue: raw)
        {
            searchEngine = engine
        } else {
            searchEngine = .google
            defaults.set(SearchEngine.google.rawValue, forKey: Keys.searchEngine)
        }
        useVerticalTabs = defaults.bool(forKey: Keys.useVerticalTabs)
        // Keep background pages resident. The previous default discarded them.
        if defaults.object(forKey: Keys.keepBackgroundTabs) == nil {
            defaults.set(false, forKey: Keys.lazyLoadBackgroundTabs)
            defaults.set(true, forKey: Keys.keepBackgroundTabs)
        }
        if defaults.object(forKey: Keys.lazyLoadBackgroundTabs) == nil {
            lazyLoadBackgroundTabs = false
            defaults.set(false, forKey: Keys.lazyLoadBackgroundTabs)
        } else {
            lazyLoadBackgroundTabs = defaults.bool(forKey: Keys.lazyLoadBackgroundTabs)
        }
        if defaults.object(forKey: Keys.blockAds) == nil {
            blockAds = true
        } else {
            blockAds = defaults.bool(forKey: Keys.blockAds)
        }
        let stored = Self.loadFavorites()
        pinnedShortcuts = stored.pins
        if stored.needsWrite {
            persistPins()
        } else {
            BookmarkIcons.shared.sync(pinnedShortcuts)
        }
        PageConfiguration.prepareProcess()
    }

    func favorite(matching url: URL) -> PinnedShortcut? {
        guard let key = SessionHistory.normalize(url)?.absoluteString else { return nil }
        return pinnedShortcuts.first { $0.url == key }
    }

    func isPinned(_ url: URL) -> Bool {
        favorite(matching: url) != nil
    }

    var canPinAnother: Bool {
        pinnedShortcuts.count < Self.favoriteCap
    }

    @discardableResult
    func pin(url: URL, title: String) -> PinnedShortcut? {
        guard let normalized = SessionHistory.normalize(url) else { return nil }
        let key = normalized.absoluteString
        if let existing = pinnedShortcuts.first(where: { $0.url == key }) {
            return existing
        }
        guard canPinAnother else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = normalized.host ?? ""
        let useHost = trimmed.isEmpty || trimmed == "New Tab" || trimmed == "Page unavailable"
        let labelSource = useHost ? (host.isEmpty ? key : host) : trimmed
        let pin = PinnedShortcut(url: key, title: String(labelSource.prefix(200)))
        pinnedShortcuts.append(pin)
        return pin
    }

    func unpin(url: URL) {
        guard let key = SessionHistory.normalize(url)?.absoluteString else { return }
        guard pinnedShortcuts.contains(where: { $0.url == key }) else { return }
        pinnedShortcuts.removeAll { $0.url == key }
    }

    /// Rewrites one saved site. Empty names fall back to the host. Returns a message when the address is not a site.
    func updateFavorite(originalURL: String, title: String, address: String) -> String? {
        guard let index = pinnedShortcuts.firstIndex(where: { $0.url == originalURL }) else { return nil }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = SessionHistory.favoriteURL(from: trimmedAddress) else {
            return "Enter a site address, like example.com."
        }
        let key = url.absoluteString
        if key != originalURL && pinnedShortcuts.contains(where: { $0.url == key }) {
            return "That address is already in Favorites."
        }
        let host = url.host ?? key
        let label = String((trimmedTitle.isEmpty ? host : trimmedTitle).prefix(200))
        var next = pinnedShortcuts
        next[index] = PinnedShortcut(url: key, title: label.isEmpty ? key : label)
        if next != pinnedShortcuts {
            pinnedShortcuts = next
        }
        return nil
    }

    func moveFavorite(_ sourceURL: String, before destinationURL: String) {
        guard sourceURL != destinationURL,
              let from = pinnedShortcuts.firstIndex(where: { $0.url == sourceURL }),
              let destination = pinnedShortcuts.firstIndex(where: { $0.url == destinationURL })
        else { return }
        var next = pinnedShortcuts
        let item = next.remove(at: from)
        let index = from < destination ? destination - 1 : destination
        next.insert(item, at: index)
        pinnedShortcuts = next
    }

    func moveFavoriteToEnd(_ sourceURL: String) {
        guard let from = pinnedShortcuts.firstIndex(where: { $0.url == sourceURL }),
              from != pinnedShortcuts.count - 1
        else { return }
        var next = pinnedShortcuts
        let item = next.remove(at: from)
        next.append(item)
        pinnedShortcuts = next
    }

    private func persistPins() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(pinnedShortcuts) {
            do {
                try FileManager.default.createDirectory(
                    at: Self.supportDirectory,
                    withIntermediateDirectories: true
                )
                try data.write(to: Self.favoritesFile, options: .atomic)
                UserDefaults.standard.removeObject(forKey: Keys.pinnedShortcuts)
            } catch {
                // Keep the list in memory. The next edit tries the file again.
            }
        }
        BookmarkIcons.shared.sync(pinnedShortcuts)
    }

    /// Prefers the favorites file. A missing file migrates the old UserDefaults list once.
    private static func loadFavorites() -> (pins: [PinnedShortcut], needsWrite: Bool) {
        let defaults = UserDefaults.standard
        if let data = try? Data(contentsOf: favoritesFile),
           let decoded = try? JSONDecoder().decode([PinnedShortcut].self, from: data) {
            defaults.removeObject(forKey: Keys.pinnedShortcuts)
            let pins = sanitize(decoded)
            return (pins, pins != decoded)
        }
        if let data = defaults.data(forKey: Keys.pinnedShortcuts),
           let decoded = try? JSONDecoder().decode([PinnedShortcut].self, from: data) {
            return (sanitize(decoded), true)
        }
        return ([], false)
    }

    private static func sanitize(_ decoded: [PinnedShortcut]) -> [PinnedShortcut] {
        var seen = Set<String>()
        var pins: [PinnedShortcut] = []
        for pin in decoded {
            guard pins.count < favoriteCap else { break }
            guard let url = URL(string: pin.url),
                  SessionHistory.normalize(url)?.absoluteString == pin.url,
                  seen.insert(pin.url).inserted
            else { continue }
            let title = pin.title
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            pins.append(PinnedShortcut(url: pin.url, title: String(title.prefix(200))))
        }
        return pins
    }
}
