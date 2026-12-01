import SwiftUI

struct BrowserView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        BrowserChrome(
            tabs: appState.tabs,
            extensions: appState.extensions,
            contentRules: appState.contentRules
        )
    }
}

private struct BrowserChrome: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject var extensions: LazyExtensionManager
    @ObservedObject var contentRules: ContentRuleStore

    var body: some View {
        Group {
            if tabs.useVerticalTabs {
                HStack(spacing: 0) {
                    TabBar(tabs: tabs, extensions: extensions)
                    VStack(spacing: 0) {
                        LocationBar(tabs: tabs)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                        Divider()
                        SplitViewContainer(tabs: tabs)
                    }
                }
            } else {
                VStack(spacing: 0) {
                    TabBar(tabs: tabs, extensions: extensions)
                    Divider()
                    LocationBar(tabs: tabs)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                    Divider()
                    SplitViewContainer(tabs: tabs)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                if !contentRules.isReady {
                    ProgressView()
                        .controlSize(.small)
                        .help(contentRules.lastError ?? "Compiling content rules…")
                }
            }
        }
    }
}
