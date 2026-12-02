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

/// Lightweight prefs — UserDefaults only, no sync service.
@MainActor
final class BrowserPreferences: ObservableObject {
    static let shared = BrowserPreferences()

    private enum Keys {
        static let searchEngine = "dormouse.searchEngine"
        static let useVerticalTabs = "dormouse.useVerticalTabs"
        static let lazyLoadBackgroundTabs = "dormouse.lazyLoadBackgroundTabs"
        static let blockAds = "dormouse.blockAds"
        static let pinnedShortcuts = "dormouse.pinnedShortcuts"
    }

    @Published var searchEngine: SearchEngine {
        didSet { UserDefaults.standard.set(searchEngine.rawValue, forKey: Keys.searchEngine) }
    }

    @Published var useVerticalTabs: Bool {
        didSet { UserDefaults.standard.set(useVerticalTabs, forKey: Keys.useVerticalTabs) }
    }

    /// Release WKWebViews for tabs that stay in the background. Default on.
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

    /// Sites saved on the new tab, in the order the user arranged them. At most eight.
    /// Visits never write this list.
    @Published var pinnedShortcuts: [PinnedShortcut] {
        didSet { persistPins() }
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
        if defaults.object(forKey: Keys.lazyLoadBackgroundTabs) == nil {
            lazyLoadBackgroundTabs = true
            defaults.set(true, forKey: Keys.lazyLoadBackgroundTabs)
        } else {
            lazyLoadBackgroundTabs = defaults.bool(forKey: Keys.lazyLoadBackgroundTabs)
        }
        if defaults.object(forKey: Keys.blockAds) == nil {
            blockAds = true
        } else {
            blockAds = defaults.bool(forKey: Keys.blockAds)
        }
        if let data = defaults.data(forKey: Keys.pinnedShortcuts),
           let decoded = try? JSONDecoder().decode([PinnedShortcut].self, from: data)
        {
            var seen = Set<String>()
            pinnedShortcuts = decoded.filter { pin in
                guard let url = URL(string: pin.url),
                      SessionHistory.normalize(url)?.absoluteString == pin.url,
                      seen.insert(pin.url).inserted
                else { return false }
                return true
            }
            .prefix(SessionHistory.tileCap)
            .map { $0 }
        } else {
            pinnedShortcuts = []
        }
        PageConfiguration.prepareProcess()
    }

    func isPinned(_ url: URL) -> Bool {
        guard let key = SessionHistory.normalize(url)?.absoluteString else { return false }
        return pinnedShortcuts.contains { $0.url == key }
    }

    func pin(url: URL, title: String) {
        guard let normalized = SessionHistory.normalize(url) else { return }
        let key = normalized.absoluteString
        guard !pinnedShortcuts.contains(where: { $0.url == key }) else { return }
        guard pinnedShortcuts.count < SessionHistory.tileCap else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = normalized.host ?? ""
        let label = String((trimmed.isEmpty ? host : trimmed).prefix(200))
        pinnedShortcuts.append(PinnedShortcut(url: key, title: label.isEmpty ? key : label))
    }

    func unpin(url: URL) {
        guard let key = SessionHistory.normalize(url)?.absoluteString else { return }
        guard pinnedShortcuts.contains(where: { $0.url == key }) else { return }
        pinnedShortcuts.removeAll { $0.url == key }
    }

    /// Replaces the saved list. Empty rows are skipped. Returns a message when a row is not a site.
    func replaceFavorites(_ drafts: [(title: String, address: String)]) -> String? {
        var next: [PinnedShortcut] = []
        var seen = Set<String>()
        for draft in drafts {
            let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let address = draft.address.trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty && address.isEmpty { continue }
            guard next.count < SessionHistory.tileCap else {
                return "Favorites holds \(SessionHistory.tileCap) sites."
            }
            guard let url = SessionHistory.favoriteURL(from: address) else {
                return "Enter a site address, like example.com."
            }
            let key = url.absoluteString
            guard seen.insert(key).inserted else {
                return "That address is already in Favorites."
            }
            let host = url.host ?? key
            let label = String((title.isEmpty ? host : title).prefix(200))
            next.append(PinnedShortcut(url: key, title: label))
        }
        if next != pinnedShortcuts {
            pinnedShortcuts = next
        }
        return nil
    }

    private func persistPins() {
        let data = try? JSONEncoder().encode(pinnedShortcuts)
        UserDefaults.standard.set(data, forKey: Keys.pinnedShortcuts)
        SessionHistory.postShortcutsChanged()
    }
}
