import Combine
import Foundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    let contentRules: ContentRuleStore
    let preferences: BrowserPreferences

    private var didBootstrap = false

    init() {
        self.contentRules = ContentRuleStore.shared
        self.preferences = BrowserPreferences.shared
        // Overlap rule lookup with window creation so the first navigation
        // already has the list and does not fetch the ads it would block.
        let rules = contentRules
        Task { await rules.prepare() }
    }

    /// One tab strip + WKWebView set per window — never share across `WindowGroup` scenes.
    func makeTabManager() -> TabManager {
        TabManager(contentRules: contentRules)
    }

    func bootstrap() async {
        guard !didBootstrap else { return }
        didBootstrap = true
        await contentRules.prepare()
    }
}

/// Owns the per-window `TabManager` so SwiftUI doesn't recreate it on redraw.
@MainActor
final class WindowSessionBridge: ObservableObject {
    private var tabs: TabManager?

    func ensure(appState: AppState) -> TabManager {
        if let tabs { return tabs }
        let created = appState.makeTabManager()
        tabs = created
        return created
    }
}
