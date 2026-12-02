import Combine
import Foundation
import SwiftUI

struct PinnedShortcut: Codable, Equatable, Identifiable {
    var url: String
    var title: String

    var id: String { url }
}

enum SearchEngine: String, CaseIterable, Identifiable {
    case duckduckgo
    case google
    case bing
    case startpage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .duckduckgo: return "DuckDuckGo"
        case .google: return "Google"
        case .bing: return "Bing"
        case .startpage: return "Startpage"
        }
    }

    var subtitle: String {
        switch self {
        case .duckduckgo: return "Private by default"
        case .google: return "Chrome-style results"
        case .bing: return "Microsoft Search"
        case .startpage: return "Google results, privacy proxy"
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
        static let blockThirdPartyCookies = "dormouse.blockThirdPartyCookies"
        static let hostActivation = "dormouse.hostActivation"
        static let disabledExtensions = "dormouse.disabledExtensions"
        static let pinnedShortcuts = "dormouse.pinnedShortcuts"
    }

    @Published var searchEngine: SearchEngine {
        didSet { UserDefaults.standard.set(searchEngine.rawValue, forKey: Keys.searchEngine) }
    }

    @Published var useVerticalTabs: Bool {
        didSet { UserDefaults.standard.set(useVerticalTabs, forKey: Keys.useVerticalTabs) }
    }

    @Published var blockThirdPartyCookies: Bool {
        didSet {
            UserDefaults.standard.set(blockThirdPartyCookies, forKey: Keys.blockThirdPartyCookies)
            PrivacyDefaults.applyCookiePolicy(blockThirdPartyCookies)
        }
    }

    @Published var hostActivationGloballyEnabled: Bool {
        didSet { UserDefaults.standard.set(hostActivationGloballyEnabled, forKey: Keys.hostActivation) }
    }

    /// Explicit new-tab pins. A preference, not a visit log. At most eight.
    @Published var pinnedShortcuts: [PinnedShortcut] {
        didSet { persistPins() }
    }

    var disabledExtensionIDs: Set<String> {
        get {
            Set(UserDefaults.standard.stringArray(forKey: Keys.disabledExtensions) ?? [])
        }
        set {
            UserDefaults.standard.set(Array(newValue).sorted(), forKey: Keys.disabledExtensions)
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: Keys.searchEngine),
           let engine = SearchEngine(rawValue: raw)
        {
            searchEngine = engine
        } else {
            searchEngine = .duckduckgo
        }
        useVerticalTabs = defaults.bool(forKey: Keys.useVerticalTabs)
        if defaults.object(forKey: Keys.blockThirdPartyCookies) == nil {
            blockThirdPartyCookies = true
        } else {
            blockThirdPartyCookies = defaults.bool(forKey: Keys.blockThirdPartyCookies)
        }
        hostActivationGloballyEnabled = defaults.bool(forKey: Keys.hostActivation)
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
        PrivacyDefaults.applyCookiePolicy(blockThirdPartyCookies)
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

    private func persistPins() {
        let data = try? JSONEncoder().encode(pinnedShortcuts)
        UserDefaults.standard.set(data, forKey: Keys.pinnedShortcuts)
        SessionHistory.shared.noteShortcutPreferencesChanged()
        SessionHistory.postShortcutsChanged()
    }
}
