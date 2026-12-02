import Foundation
import WebKit

/// WebKit configuration for every browsing context.
///
/// Paint as soon as bytes arrive, and fully suspend a page that is not in a
/// window. Suspension pauses script and layout so WebKit can drop that page's
/// compositor. A page that is playing media or still loading is not idle, so
/// it keeps running. The user agent stays the system WebKit string.
enum PageConfiguration {
    /// One ephemeral store shared by private tabs so cookies work across those
    /// tabs without touching the default store.
    private static let sharedPrivateStore = WKWebsiteDataStore.nonPersistent()
    private static var didPrepare = false

    static func makeConfiguration(privateBrowsing: Bool) -> WKWebViewConfiguration {
        prepareProcess()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = privateBrowsing
            ? sharedPrivateStore
            : .default()
        applyScheduling(config)
        config.allowsAirPlayForMediaPlayback = true
        config.upgradeKnownHostsToHTTPS = true
        return config
    }

    /// Popups arrive with WebKit's own configuration. Keep its process and data
    /// store; install the same scheduling policy as every other page.
    static func applyScheduling(_ config: WKWebViewConfiguration) {
        config.suppressesIncrementalRendering = false
        config.preferences.isElementFullscreenEnabled = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.preferences.inactiveSchedulingPolicy = .suspend
        config.defaultWebpagePreferences.allowsContentJavaScript = true
    }

    static func tune(_ webView: WKWebView) {
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        // An opaque backdrop. A transparent web view keeps a second framebuffer
        // behind the page so the compositor can blend it. That surface is never shown.
        webView.underPageBackgroundColor = .windowBackgroundColor
    }

    /// Drop legacy storage-policy keys and wake WebKit's network process.
    /// The first real navigation then doesn't pay for process launch.
    static func prepareProcess() {
        guard !didPrepare else { return }
        didPrepare = true
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "WebKitStorageBlockingPolicy")
        defaults.removeObject(forKey: "BlockStoragePolicy")
        defaults.removeObject(forKey: "dormouse.blockThirdPartyCookies")
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { _ in }
    }
}
