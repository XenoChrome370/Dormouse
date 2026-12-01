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
    @State private var showFindBar = false

    private var isPrivateChrome: Bool {
        tabs.activeTab?.isPrivate == true
    }

    var body: some View {
        Group {
            if tabs.useVerticalTabs {
                HStack(spacing: 0) {
                    TabBar(tabs: tabs, extensions: extensions)
                    pageColumn
                }
            } else {
                VStack(spacing: 0) {
                    TabBar(tabs: tabs, extensions: extensions)
                    pageColumn
                }
            }
        }
        .background(chromeBackground)
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                if !contentRules.isReady {
                    ProgressView()
                        .controlSize(.small)
                        .help(contentRules.lastError ?? "Compiling content rules…")
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dormouseToggleFindBar)) { note in
            if let manager = note.object as? TabManager, manager !== tabs { return }
            if note.object == nil, FocusedBrowser.tabs !== tabs { return }
            showFindBar.toggle()
            if !showFindBar {
                tabs.findInActiveTab("", backwards: false) { _ in }
            }
        }
        .animation(.easeOut(duration: 0.16), value: showFindBar)
        .animation(.easeOut(duration: 0.2), value: isPrivateChrome)
    }

    private var pageColumn: some View {
        VStack(spacing: 0) {
            toolbar
            NavigationProgressBar(tabs: tabs)
            if showFindBar {
                FindBar(tabs: tabs, isPresented: $showFindBar)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            SplitViewContainer(tabs: tabs)
        }
    }

    /// Chrome layout: nav + omnibox left/center, extensions/window actions on the right.
    private var toolbar: some View {
        HStack(spacing: 6) {
            LocationBar(tabs: tabs)
            if !tabs.useVerticalTabs {
                ToolbarTrailingActions(tabs: tabs, extensions: extensions)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(chromeBackground)
    }

    private var chromeBackground: Color {
        if isPrivateChrome {
            return ChromeTheme.privateChromeBackground
        }
        return Color(nsColor: .windowBackgroundColor)
    }
}
