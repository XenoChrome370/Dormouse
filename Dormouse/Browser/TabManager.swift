import Combine
import Foundation
import ObjectiveC
import WebKit

struct BrowserTab: Identifiable, Hashable {
    let id: UUID
    var title: String
    var url: URL?
    var isLoading: Bool
    var canGoBack: Bool
    var canGoForward: Bool
    var isPrivate: Bool

    init(
        id: UUID = UUID(),
        title: String = "New Tab",
        url: URL? = nil,
        isLoading: Bool = false,
        canGoBack: Bool = false,
        canGoForward: Bool = false,
        isPrivate: Bool = false
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.isLoading = isLoading
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
        self.isPrivate = isPrivate
    }
}

@MainActor
final class TabManager: ObservableObject {
    @Published var tabs: [BrowserTab] = []
    @Published var activeTabID: UUID?
    @Published var splitSecondaryTabID: UUID?
    @Published var isSplitViewEnabled = false
    @Published var useVerticalTabs = false

    /// Strong references to live WKWebViews keyed by tab id.
    private var webViews: [UUID: WKWebView] = [:]
    private let contentRules: ContentRuleStore
    private let extensions: LazyExtensionManager

    init(contentRules: ContentRuleStore, extensions: LazyExtensionManager) {
        self.contentRules = contentRules
        self.extensions = extensions
        _ = newTab(privateBrowsing: false)
    }

    var activeTab: BrowserTab? {
        tabs.first { $0.id == activeTabID }
    }

    var splitSecondaryTab: BrowserTab? {
        guard let splitSecondaryTabID else { return nil }
        return tabs.first { $0.id == splitSecondaryTabID }
    }

    // MARK: - Tab lifecycle

    @discardableResult
    func newTab(privateBrowsing: Bool = false, url: URL? = nil) -> BrowserTab {
        var tab = BrowserTab(isPrivate: privateBrowsing)
        let webView = makeWebView(for: tab)
        webViews[tab.id] = webView
        tabs.append(tab)
        activeTabID = tab.id

        if let url {
            webView.load(URLRequest(url: url))
            tab.url = url
            updateTab(tab)
        } else {
            loadStartPage(webView)
        }
        return tab
    }

    func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        webViews[id]?.stopLoading()
        webViews.removeValue(forKey: id)
        tabs.remove(at: index)

        if splitSecondaryTabID == id {
            splitSecondaryTabID = nil
            isSplitViewEnabled = false
        }

        if activeTabID == id {
            activeTabID = tabs[safe: max(0, index - 1)]?.id ?? tabs.first?.id
        }

        if tabs.isEmpty {
            newTab()
        }
    }

    func closeActiveTab() {
        guard let activeTabID else { return }
        closeTab(activeTabID)
    }

    func selectTab(_ id: UUID) {
        activeTabID = id
    }

    func webView(for id: UUID) -> WKWebView? {
        webViews[id]
    }

    func activeWebView() -> WKWebView? {
        guard let activeTabID else { return nil }
        return webViews[activeTabID]
    }

    // MARK: - Navigation

    func navigateActive(to raw: String) {
        guard let webView = activeWebView() else { return }
        let destination = LocationResolver.resolve(raw)
        webView.load(URLRequest(url: destination))
        if var tab = activeTab {
            tab.url = destination
            updateTab(tab)
        }
    }

    func goBack() { activeWebView()?.goBack() }
    func goForward() { activeWebView()?.goForward() }
    func reload() { activeWebView()?.reload() }

    // MARK: - Split view

    func toggleSplitView() {
        if isSplitViewEnabled {
            isSplitViewEnabled = false
            splitSecondaryTabID = nil
            return
        }
        // Pair active tab with the next tab, or create a new one.
        guard let active = activeTabID else { return }
        if let secondary = tabs.first(where: { $0.id != active })?.id {
            splitSecondaryTabID = secondary
        } else {
            let created = newTab()
            splitSecondaryTabID = created.id
            activeTabID = active
        }
        isSplitViewEnabled = true
    }

    // MARK: - WebView factory

    private func makeWebView(for tab: BrowserTab) -> WKWebView {
        let config = PrivacyDefaults.makeConfiguration(privateBrowsing: tab.isPrivate)
        contentRules.apply(to: config)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = PrivacyDefaults.sanitizedUserAgent
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true

        let coordinator = WebViewNavigator(tabID: tab.id, tabManager: self, extensions: extensions)
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        // Retain coordinator via associated object on the web view.
        objc_setAssociatedObject(
            webView,
            &WebViewNavigator.associateKey,
            coordinator,
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
        return webView
    }

    private func loadStartPage(_ webView: WKWebView) {
        let html = """
        <!DOCTYPE html><html><head><meta charset="utf-8">
        <title>New Tab</title>
        <style>
          html,body{height:100%;margin:0;font:15px/1.45 -apple-system,BlinkMacSystemFont,sans-serif;
            background:radial-gradient(1200px 600px at 20% 0%,#1c2433,#0e1116 60%);color:#e8ecf2}
          main{min-height:100%;display:grid;place-items:center;text-align:center;padding:2rem}
          h1{font-weight:600;letter-spacing:.02em;margin:0 0 .4rem;font-size:1.6rem}
          p{opacity:.7;margin:0}
        </style></head>
        <body><main>
          <div>
            <h1>Dormouse</h1>
            <p>Privacy-first WebKit browser — press ⌘L to search</p>
          </div>
        </main></body></html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: "dormouse://newtab"))
    }

    func updateTab(_ tab: BrowserTab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tabs[index] = tab
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - Navigation delegate

@MainActor
final class WebViewNavigator: NSObject, WKNavigationDelegate, WKUIDelegate {
    static var associateKey: UInt8 = 0

    let tabID: UUID
    weak var tabManager: TabManager?
    weak var extensions: LazyExtensionManager?

    init(tabID: UUID, tabManager: TabManager, extensions: LazyExtensionManager) {
        self.tabID = tabID
        self.tabManager = tabManager
        self.extensions = extensions
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        mutate { tab in
            tab.isLoading = true
            tab.url = webView.url
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        mutate { tab in
            tab.isLoading = false
            tab.title = webView.title?.isEmpty == false ? webView.title! : (webView.url?.host ?? "Tab")
            tab.url = webView.url
            tab.canGoBack = webView.canGoBack
            tab.canGoForward = webView.canGoForward
        }

        if let url = webView.url, let extensions {
            // Host-rule trigger: only injects when user opted into host activation.
            let packs = extensions.contentScriptsForNavigation(url: url)
            for (_, scripts) in packs {
                for script in scripts {
                    webView.configuration.userContentController.addUserScript(script)
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        mutate { $0.isLoading = false }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        mutate { $0.isLoading = false }
    }

    private func mutate(_ body: (inout BrowserTab) -> Void) {
        guard let tabManager,
              let index = tabManager.tabs.firstIndex(where: { $0.id == tabID }) else { return }
        var tab = tabManager.tabs[index]
        body(&tab)
        tabManager.updateTab(tab)
    }
}
