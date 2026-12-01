import Combine
import Foundation
import SwiftUI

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
        PrivacyDefaults.applyCookiePolicy(blockThirdPartyCookies)
    }
}
