import AppKit
import Combine
import Foundation
import ObjectiveC
import SwiftUI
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
    /// Shared strip motion for open/close so keyboard and click paths match.
    static let tabStripAnimation: Animation = .snappy(duration: 0.22)

    @Published var tabs: [BrowserTab] = []
    @Published var activeTabID: UUID?
    @Published var splitSecondaryTabID: UUID?
    @Published var isSplitViewEnabled = false
    @Published var useVerticalTabs: Bool {
        didSet { BrowserPreferences.shared.useVerticalTabs = useVerticalTabs }
    }

    /// Strong references to live WKWebViews keyed by tab id.
    private var webViews: [UUID: WKWebView] = [:]
    /// Progress lives off `tabs` so a loading tick does not redraw chrome or web views.
    private var loadStates: [UUID: TabLoadState] = [:]
    private var appliedRuleRevision: [UUID: Int] = [:]
    private var closedTabStack: [ClosedTab] = []
    private let contentRules: ContentRuleStore
    private let extensions: LazyExtensionManager
    private var rulesCancellable: AnyCancellable?
    private var titleObservations: [UUID: NSKeyValueObservation] = [:]
    private var urlObservations: [UUID: NSKeyValueObservation] = [:]

    var cosmeticUserScript: WKUserScript? { contentRules.cosmeticScript }

    private struct ClosedTab {
        let url: URL?
        let title: String
        let isPrivate: Bool
    }

    init(contentRules: ContentRuleStore, extensions: LazyExtensionManager) {
        self.contentRules = contentRules
        self.extensions = extensions
        self.useVerticalTabs = BrowserPreferences.shared.useVerticalTabs
        rulesCancellable = contentRules.$revision.sink { [weak self] revision in
            guard revision > 0 else { return }
            self?.applyRulesToExistingWebViews()
        }
        _ = newTab(privateBrowsing: false)
    }

    func loadState(for id: UUID) -> TabLoadState? {
        loadStates[id]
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
    func newTab(
        privateBrowsing: Bool = false,
        url: URL? = nil,
        focusOmnibox: Bool = true,
        showStartPage: Bool = true
    ) -> BrowserTab {
        var tab = BrowserTab(isPrivate: privateBrowsing)
        let webView = makeWebView(for: tab)
        webViews[tab.id] = webView
        withAnimation(Self.tabStripAnimation) {
            tabs.append(tab)
            activeTabID = tab.id
        }

        if let url {
            webView.load(URLRequest(url: url))
            tab.url = url
            updateTab(tab)
        } else if showStartPage {
            loadStartPage(webView, isPrivate: privateBrowsing)
            if focusOmnibox {
                NotificationCenter.default.post(name: .dormouseFocusLocationBar, object: self)
            }
        }
        return tab
    }

    func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let closing = tabs[index]
        // Remember URL so ⌘⇧T can restore — skip empty new-tab shells.
        if closing.url != nil || closing.title != "New Tab" {
            closedTabStack.append(
                ClosedTab(url: closing.url, title: closing.title, isPrivate: closing.isPrivate)
            )
            if closedTabStack.count > 25 {
                closedTabStack.removeFirst(closedTabStack.count - 25)
            }
        }

        if let webView = webViews[id] {
            if let navigator = objc_getAssociatedObject(webView, &WebViewNavigator.associateKey) as? WebViewNavigator {
                navigator.prepareForClose()
            }
            webView.stopLoading()
        }
        webViews.removeValue(forKey: id)
        loadStates.removeValue(forKey: id)
        appliedRuleRevision.removeValue(forKey: id)
        titleObservations[id]?.invalidate()
        titleObservations.removeValue(forKey: id)
        urlObservations[id]?.invalidate()
        urlObservations.removeValue(forKey: id)

        withAnimation(Self.tabStripAnimation) {
            tabs.remove(at: index)

            if splitSecondaryTabID == id {
                splitSecondaryTabID = nil
                isSplitViewEnabled = false
            }

            if activeTabID == id {
                // Prefer the right-hand neighbor (Chrome), then left, then first.
                activeTabID = tabs[safe: index]?.id
                    ?? tabs[safe: index - 1]?.id
                    ?? tabs.first?.id
            }

            // Never leave both panes pointing at the same tab.
            if isSplitViewEnabled, activeTabID == splitSecondaryTabID {
                splitSecondaryTabID = tabs.first(where: { $0.id != activeTabID })?.id
                if splitSecondaryTabID == nil {
                    isSplitViewEnabled = false
                }
            }
        }

        if tabs.isEmpty {
            newTab()
        }
    }

    func closeActiveTab() {
        guard let activeTabID else { return }
        closeTab(activeTabID)
    }

    @discardableResult
    func reopenClosedTab() -> BrowserTab? {
        guard let closed = closedTabStack.popLast() else { return nil }
        return newTab(privateBrowsing: closed.isPrivate, url: closed.url, focusOmnibox: false)
    }

    var canReopenClosedTab: Bool { !closedTabStack.isEmpty }

    func selectTab(_ id: UUID) {
        // In split view, clicking the secondary pane swaps roles so both hosts
        // keep distinct WKWebViews.
        if isSplitViewEnabled,
           id == splitSecondaryTabID,
           let current = activeTabID,
           current != id
        {
            splitSecondaryTabID = current
        }
        activeTabID = id
    }

    /// Chrome: ⌘1…⌘8 select tab by 1-based index; ⌘9 jumps to last.
    func selectTab(atOneBasedIndex index: Int) {
        guard !tabs.isEmpty else { return }
        if index >= 9 {
            if let last = tabs.last?.id { selectTab(last) }
            return
        }
        let i = index - 1
        guard tabs.indices.contains(i) else { return }
        selectTab(tabs[i].id)
    }

    func selectNextTab() {
        guard let activeTabID,
              let index = tabs.firstIndex(where: { $0.id == activeTabID }),
              !tabs.isEmpty
        else { return }
        selectTab(tabs[(index + 1) % tabs.count].id)
    }

    func selectPreviousTab() {
        guard let activeTabID,
              let index = tabs.firstIndex(where: { $0.id == activeTabID }),
              !tabs.isEmpty
        else { return }
        selectTab(tabs[(index - 1 + tabs.count) % tabs.count].id)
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
        navigate(webView, tabID: activeTabID, to: raw)
    }

    func navigate(_ webView: WKWebView, tabID: UUID?, to raw: String) {
        switch LocationResolver.resolve(raw) {
        case .startPage:
            loadStartPage(webView, isPrivate: tab(for: tabID)?.isPrivate ?? false)
            if var tab = tab(for: tabID) {
                tab.url = nil
                tab.title = "New Tab"
                updateTab(tab)
            }
        case .url(let destination):
            webView.load(URLRequest(url: destination))
            if var tab = tab(for: tabID) {
                tab.url = destination
                tab.isLoading = true
                updateTab(tab)
            }
        }
    }

    /// Target for `window.open` / `target=_blank`. May be blank so WebKit can finish the load.
    func openURLInNewTab(_ url: URL?, from opener: WKWebView) -> WKWebView {
        let privateBrowsing = tabs.first(where: { webViews[$0.id] === opener })?.isPrivate ?? false
        let isBlank = url == nil
            || url?.scheme?.lowercased() == "about"
            || url?.absoluteString.isEmpty == true
        let tab: BrowserTab
        if isBlank {
            tab = newTab(privateBrowsing: privateBrowsing, focusOmnibox: false, showStartPage: false)
        } else if let url {
            tab = newTab(privateBrowsing: privateBrowsing, url: url, focusOmnibox: false)
        } else {
            tab = newTab(privateBrowsing: privateBrowsing, focusOmnibox: false, showStartPage: false)
        }
        return webViews[tab.id]!
    }

    func goBack() { activeWebView()?.goBack() }
    func goForward() { activeWebView()?.goForward() }
    func reload() {
        guard let webView = activeWebView() else { return }
        // Start page is loadHTMLString(baseURL: about:blank). WKWebView.reload()
        // only reloads the blank document and wipes the injected HTML.
        if isCommittedStartPage(webView) {
            loadStartPage(webView, isPrivate: activeTab?.isPrivate ?? false, replace: true)
            return
        }
        webView.reload()
    }
    func stopLoading() {
        activeWebView()?.stopLoading()
        if let activeTabID {
            loadStates[activeTabID]?.apply(progress: 0, isLoading: false)
        }
        if var tab = activeTab {
            tab.isLoading = false
            updateTab(tab)
        }
    }

    func setLoad(progress: Double? = nil, isLoading: Bool? = nil, for id: UUID) {
        loadStates[id]?.apply(progress: progress, isLoading: isLoading)
    }

    // MARK: - Split view

    func toggleSplitView() {
        if isSplitViewEnabled {
            isSplitViewEnabled = false
            splitSecondaryTabID = nil
            return
        }
        guard let active = activeTabID else { return }
        let privateBrowsing = activeTab?.isPrivate ?? false

        if let secondary = nextTabID(after: active) {
            splitSecondaryTabID = secondary
        } else {
            let created = newTab(privateBrowsing: privateBrowsing, focusOmnibox: true)
            splitSecondaryTabID = created.id
            activeTabID = active
        }

        if splitSecondaryTabID == active {
            splitSecondaryTabID = nil
            isSplitViewEnabled = false
            return
        }
        isSplitViewEnabled = true
    }

    private func nextTabID(after id: UUID) -> UUID? {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else {
            return tabs.first(where: { $0.id != id })?.id
        }
        if let right = tabs[safe: index + 1]?.id { return right }
        return tabs.first(where: { $0.id != id })?.id
    }

    // MARK: - WebView factory

    private func applyRulesToExistingWebViews() {
        for (id, webView) in webViews {
            applyRules(to: webView, id: id)
        }
    }

    /// Content rules compile after the first tab exists. Install once per revision
    /// so a launch doesn't pay WebKit's rule compile on every new tab.
    private func applyRules(to webView: WKWebView, id: UUID) {
        let revision = contentRules.revision
        guard revision > 0 else { return }
        if appliedRuleRevision[id] == revision { return }
        let controller = webView.configuration.userContentController
        if appliedRuleRevision[id] != nil {
            controller.removeAllContentRuleLists()
            controller.removeAllUserScripts()
            if let navigator = objc_getAssociatedObject(webView, &WebViewNavigator.associateKey) as? WebViewNavigator {
                navigator.resetContentScriptTracking()
            }
        }
        contentRules.apply(to: controller)
        appliedRuleRevision[id] = revision
    }

    private func makeWebView(for tab: BrowserTab) -> WKWebView {
        let config = PrivacyDefaults.makeConfiguration(privateBrowsing: tab.isPrivate)
        loadStates[tab.id] = TabLoadState()

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = PrivacyDefaults.sanitizedUserAgent
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        // Matches the new-tab field so the first paint isn't a white flash.
        webView.underPageBackgroundColor = .windowBackgroundColor

        let coordinator = WebViewNavigator(tabID: tab.id, tabManager: self, extensions: extensions)
        config.userContentController.add(coordinator, name: "dormouse")
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        coordinator.attachProgressObserver(to: webView)
        attachPageObservers(to: webView, tabID: tab.id)
        // Retain coordinator via associated object on the web view.
        objc_setAssociatedObject(
            webView,
            &WebViewNavigator.associateKey,
            coordinator,
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
        applyRules(to: webView, id: tab.id)
        return webView
    }

    private func attachPageObservers(to webView: WKWebView, tabID: UUID) {
        titleObservations[tabID]?.invalidate()
        urlObservations[tabID]?.invalidate()

        titleObservations[tabID] = webView.observe(\.title, options: [.new]) { [weak self] webView, _ in
            let title = webView.title
            Task { @MainActor in
                self?.publishTitle(title, for: tabID)
            }
        }
        urlObservations[tabID] = webView.observe(\.url, options: [.new]) { [weak self] webView, _ in
            let url = webView.url
            let canBack = webView.canGoBack
            let canForward = webView.canGoForward
            Task { @MainActor in
                self?.publishURL(url, canGoBack: canBack, canGoForward: canForward, for: tabID)
            }
        }
    }

    private func publishTitle(_ title: String?, for id: UUID) {
        guard var tab = tab(for: id) else { return }
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty, trimmed != tab.title else { return }
        tab.title = trimmed
        updateTab(tab)
    }

    private func publishURL(_ url: URL?, canGoBack: Bool, canGoForward: Bool, for id: UUID) {
        guard var tab = tab(for: id) else { return }
        let publicURL = WebViewNavigator.publicURL(from: url)
        var changed = false
        if tab.url != publicURL {
            // Don't clobber a pending omnibox URL with the previous committed page.
            if publicURL != nil || !tab.isLoading {
                tab.url = publicURL
                changed = true
            }
        }
        if tab.canGoBack != canGoBack {
            tab.canGoBack = canGoBack
            changed = true
        }
        if tab.canGoForward != canGoForward {
            tab.canGoForward = canGoForward
            changed = true
        }
        if changed { updateTab(tab) }
    }

    private func isCommittedStartPage(_ webView: WKWebView) -> Bool {
        // Only rebuild when the committed document is still the new-tab page.
        // A provisional navigation away from about:blank must not be cancelled.
        guard let url = webView.url else { return false }
        return url.scheme?.lowercased() == "about"
    }

    private func loadStartPage(_ webView: WKWebView, isPrivate: Bool, replace: Bool = false) {
        let html = StartPage.html(
            searchEngineName: BrowserPreferences.shared.searchEngine.title,
            isPrivate: isPrivate
        )
        // about:blank stays inside WKWebView — never a custom scheme Launch Services can steal.
        if replace, webView.url?.scheme?.lowercased() == "about" {
            webView.loadHTMLString(html, baseURL: URL(string: "about:blank"))
        } else {
            webView.loadHTMLString(html, baseURL: URL(string: "about:blank"))
        }
    }

    func showLoadError(_ error: Error, in webView: WKWebView, tabID: UUID) {
        let nsError = error as NSError
        let message = nsError.localizedDescription
        let failed = (nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.absoluteString
            ?? (nsError.userInfo[NSURLErrorFailingURLStringErrorKey] as? String)
            ?? tab(for: tabID)?.url?.absoluteString
            ?? ""
        let html = """
        <!DOCTYPE html><html><head><meta charset="utf-8">
        <style>
          :root { color-scheme: light dark; }
          body { margin: 0; font: 15px -apple-system, BlinkMacSystemFont, sans-serif;
                 background: #f5f5f7; color: #1d1d1f;
                 display: flex; min-height: 100vh; align-items: center; justify-content: center; }
          @media (prefers-color-scheme: dark) {
            body { background: #1c1c1e; color: #f5f5f7; }
          }
          main { max-width: 420px; padding: 32px; }
          h1 { font-size: 22px; font-weight: 600; margin: 0 0 8px; }
          p { margin: 0 0 12px; opacity: 0.72; line-height: 1.45; }
          code { font: 12px ui-monospace, Menlo, monospace; opacity: 0.85; word-break: break-all; }
        </style></head><body><main>
          <h1>Can't open this page</h1>
          <p>\(htmlEscape(message))</p>
          <p><code>\(htmlEscape(failed))</code></p>
        </main></body></html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: "about:blank"))
        if var tab = tab(for: tabID) {
            tab.isLoading = false
            tab.title = "Page unavailable"
            updateTab(tab)
        }
    }

    private func htmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func tab(for id: UUID?) -> BrowserTab? {
        guard let id else { return nil }
        return tabs.first { $0.id == id }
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

// MARK: - Load progress
//
// Kept off `BrowserTab` so estimated-progress ticks don't invalidate the tab
// strip, omnibox, or WKWebView representable.

@MainActor
final class TabLoadState: ObservableObject {
    struct Model: Equatable {
        var progress: Double = 0
        var isLoading: Bool = false
    }

    @Published private(set) var model = Model()

    func apply(progress: Double? = nil, isLoading: Bool? = nil) {
        var next = model
        if let progress { next.progress = progress }
        if let isLoading { next.isLoading = isLoading }
        guard next != model else { return }
        model = next
    }
}

// MARK: - Navigation delegate

@MainActor
final class WebViewNavigator: NSObject, WKNavigationDelegate, WKUIDelegate {
    static var associateKey: UInt8 = 0

    let tabID: UUID
    weak var tabManager: TabManager?
    weak var extensions: LazyExtensionManager?
    private weak var trackedWebView: WKWebView?
    private var progressObservation: NSKeyValueObservation?
    private var lastPublishedProgress: Double = 0
    /// "-" means this web view has no extension content scripts installed.
    private var appliedScriptKey: String?
    private var pendingNavigationURL: URL?

    init(tabID: UUID, tabManager: TabManager, extensions: LazyExtensionManager) {
        self.tabID = tabID
        self.tabManager = tabManager
        self.extensions = extensions
    }

    func attachProgressObserver(to webView: WKWebView) {
        trackedWebView = webView
        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
            let value = webView.estimatedProgress
            Task { @MainActor [weak self] in
                self?.publishProgress(value)
            }
        }
    }

    func prepareForClose() {
        progressObservation?.invalidate()
        progressObservation = nil
        trackedWebView?.configuration.userContentController.removeScriptMessageHandler(forName: "dormouse")
        trackedWebView = nil
    }

    func resetContentScriptTracking() {
        appliedScriptKey = nil
    }

    /// Start-page search field. Same resolver as the omnibox, including bangs.
    func openFromStartPage(_ raw: String, in webView: WKWebView) {
        guard case .url(let destination) = LocationResolver.resolve(raw) else { return }
        pendingNavigationURL = destination
        webView.load(URLRequest(url: destination))
        mutate { tab in
            tab.url = destination
            tab.isLoading = true
        }
    }

    private func publishProgress(_ value: Double) {
        let clamped = min(max(value, 0), 1)
        // WebKit resets estimatedProgress to 0 at the start of a load. Ignore
        // that dip once we've already shown a higher value for this navigation.
        if clamped + 0.001 < lastPublishedProgress && clamped < 1 {
            return
        }
        let delta = abs(clamped - lastPublishedProgress)
        guard clamped >= 1 || delta >= 0.04 else { return }
        lastPublishedProgress = clamped
        tabManager?.setLoad(progress: clamped, for: tabID)
    }

    private func installContentScripts(on webView: WKWebView, url: URL) {
        guard let extensions else { return }
        if !extensions.hasHostActivatedExtensions {
            if let appliedScriptKey, appliedScriptKey != "-" {
                restoreBaseScripts(on: webView)
            }
            appliedScriptKey = "-"
            return
        }

        let packs = extensions.contentScriptsForNavigation(url: url)
        let extras = packs.flatMap(\.1)
        let host = url.host ?? ""
        let identity = extras.map(\.source).joined(separator: "\u{1e}")
        let key = extras.isEmpty ? "-" : "\(host)#\(identity.hashValue)"
        if key == appliedScriptKey { return }
        let hadExtras = appliedScriptKey.map { $0 != "-" } ?? false
        appliedScriptKey = key
        if extras.isEmpty && !hadExtras { return }

        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        if let script = tabManager?.cosmeticUserScript {
            controller.addUserScript(script)
        }
        for script in extras {
            controller.addUserScript(script)
        }
    }

    private func restoreBaseScripts(on webView: WKWebView) {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        if let script = tabManager?.cosmeticUserScript {
            controller.addUserScript(script)
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        // Keep unknown custom schemes inside the app — never bounce to Finder/Launch Services.
        if let scheme = navigationAction.request.url?.scheme?.lowercased(),
           scheme == "dormouse"
        {
            decisionHandler(.cancel)
            tabManager?.navigate(webView, tabID: tabID, to: "")
            return
        }
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        if isMainFrame, let url = navigationAction.request.url {
            installContentScripts(on: webView, url: url)
            if let publicURL = Self.publicURL(from: url) {
                pendingNavigationURL = publicURL
                mutate { tab in
                    tab.url = publicURL
                    tab.isLoading = true
                }
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        lastPublishedProgress = 0.05
        tabManager?.setLoad(progress: 0.05, isLoading: true, for: tabID)
        mutate { tab in
            tab.isLoading = true
            tab.canGoBack = webView.canGoBack
            tab.canGoForward = webView.canGoForward
            // Prefer the URL we already accepted in decidePolicy — webView.url is
            // still the previous committed page at provisional start.
            if let pending = pendingNavigationURL {
                tab.url = pending
            } else if let publicURL = Self.publicURL(from: webView.url) {
                tab.url = publicURL
            }
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        let publicURL = Self.publicURL(from: webView.url) ?? pendingNavigationURL
        mutate { tab in
            if let publicURL {
                tab.url = publicURL
            }
            tab.canGoBack = webView.canGoBack
            tab.canGoForward = webView.canGoForward
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let publicURL = Self.publicURL(from: webView.url)
        pendingNavigationURL = nil
        lastPublishedProgress = 1
        tabManager?.setLoad(progress: 1, isLoading: false, for: tabID)
        mutate { tab in
            tab.isLoading = false
            if publicURL == nil {
                tab.title = webView.title?.isEmpty == false ? webView.title! : "New Tab"
            } else {
                tab.title = webView.title?.isEmpty == false ? webView.title! : (publicURL?.host ?? "Tab")
            }
            tab.url = publicURL
            tab.canGoBack = webView.canGoBack
            tab.canGoForward = webView.canGoForward
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        pendingNavigationURL = nil
        lastPublishedProgress = 0
        tabManager?.setLoad(progress: 0, isLoading: false, for: tabID)
        tabManager?.showLoadError(error, in: webView, tabID: tabID)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // Cancelled navigations (-999) fire this on every stop / redirect. Don't
        // treat them as a failed load or the stop button flickers.
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        pendingNavigationURL = nil
        lastPublishedProgress = 0
        tabManager?.setLoad(progress: 0, isLoading: false, for: tabID)
        tabManager?.showLoadError(error, in: webView, tabID: tabID)
    }

    // MARK: - UI delegate (popups + dialogs)

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        tabManager?.openURLInNewTab(navigationAction.request.url, from: webView)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        presentDialog(
            host: frame.request.url?.host,
            message: message,
            webView: webView,
            confirm: false,
            prompt: nil,
            defaultText: nil
        ) { _ in completionHandler() }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        presentDialog(
            host: frame.request.url?.host,
            message: message,
            webView: webView,
            confirm: true,
            prompt: nil,
            defaultText: nil
        ) { accepted in completionHandler(accepted != nil) }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        presentDialog(
            host: frame.request.url?.host,
            message: prompt,
            webView: webView,
            confirm: true,
            prompt: true,
            defaultText: defaultText
        ) { completionHandler($0) }
    }

    private func presentDialog(
        host: String?,
        message: String,
        webView: WKWebView,
        confirm: Bool,
        prompt: Bool?,
        defaultText: String?,
        completion: @escaping (String?) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = host ?? "JavaScript"
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        if confirm {
            alert.addButton(withTitle: "Cancel")
        }
        var field: NSTextField?
        if prompt != nil {
            let input = NSTextField(string: defaultText ?? "")
            input.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
            alert.accessoryView = input
            field = input
        }

        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertFirstButtonReturn {
                completion(field?.stringValue ?? "")
            } else {
                completion(nil)
            }
        }

        if let window = webView.window ?? NSApp.keyWindow {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }

    static func publicURL(from url: URL?) -> URL? {
        guard let url else { return nil }
        if url.scheme?.lowercased() == "about" { return nil }
        if url.scheme?.lowercased() == "dormouse" { return nil }
        return url
    }

    private func mutate(_ body: (inout BrowserTab) -> Void) {
        guard let tabManager,
              let index = tabManager.tabs.firstIndex(where: { $0.id == tabID }) else { return }
        var tab = tabManager.tabs[index]
        body(&tab)
        tabManager.updateTab(tab)
    }
}

extension WebViewNavigator: WKScriptMessageHandler {
    nonisolated func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == "dormouse", let query = message.body as? String else { return }
        let webView = message.webView
        let frameURL = message.frameInfo.request.url
        Task { @MainActor in
            guard let webView else { return }
            // Only the new-tab page may drive navigation through this bridge.
            let pageURL = frameURL ?? webView.url
            guard let pageURL, pageURL.scheme?.lowercased() == "about" else { return }
            self.openFromStartPage(query, in: webView)
        }
    }
}
