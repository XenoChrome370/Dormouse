import Combine
import Foundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    let contentRules: ContentRuleStore
    let extensions: LazyExtensionManager
    let preferences: BrowserPreferences

    private var didBootstrap = false

    init() {
        let rules = ContentRuleStore.shared
        let ext = LazyExtensionManager()
        let prefs = BrowserPreferences.shared
        self.contentRules = rules
        self.extensions = ext
        self.preferences = prefs
    }

    /// One tab strip + WKWebView set per window — never share across `WindowGroup` scenes.
    func makeTabManager() -> TabManager {
        TabManager(contentRules: contentRules, extensions: extensions)
    }

    func bootstrap() async {
        guard !didBootstrap else { return }
        didBootstrap = true
        // Metadata-only extension registration — no workers spawned.
        FocusedBrowser.bindExtensions(extensions)
        extensions.registerBundledExtensions()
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
