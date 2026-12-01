import Combine
import Foundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    let contentRules: ContentRuleStore
    let extensions: LazyExtensionManager
    let tabs: TabManager

    init() {
        let rules = ContentRuleStore.shared
        let ext = LazyExtensionManager()
        self.contentRules = rules
        self.extensions = ext
        self.tabs = TabManager(contentRules: rules, extensions: ext)
    }

    func bootstrap() async {
        // Metadata-only extension registration — no workers spawned.
        extensions.registerBundledExtensions()
        await contentRules.prepare()
    }
}
