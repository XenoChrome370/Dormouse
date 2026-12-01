import SwiftUI

struct BrowserView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var session = WindowSessionBridge()

    var body: some View {
        let tabs = session.ensure(appState: appState)
        BrowserChrome(
            tabs: tabs,
            extensions: appState.extensions,
            contentRules: appState.contentRules
        )
        .background(WindowFocusBinder(tabs: tabs))
        .onAppear { FocusedBrowser.activate(tabs) }
        .onOpenURL { url in
            FocusedBrowser.activate(tabs)
            tabs.newTab(url: url)
        }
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
                        toolbar
                        NavigationProgressBar(tabs: tabs)
                        SplitViewContainer(tabs: tabs)
                    }
                }
            } else {
                VStack(spacing: 0) {
                    TabBar(tabs: tabs, extensions: extensions)
                    toolbar
                    NavigationProgressBar(tabs: tabs)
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

    /// Chrome layout: nav + omnibox left/center, extensions/window actions on the right.
    private var toolbar: some View {
        HStack(spacing: 8) {
            LocationBar(tabs: tabs)
            if !tabs.useVerticalTabs {
                ToolbarTrailingActions(tabs: tabs, extensions: extensions)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
