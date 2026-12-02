import Foundation
import WebKit

/// WebKit configuration for every browsing context.
///
/// Paint as soon as bytes arrive. A page that is not in a window is throttled,
/// not suspended: switching back does not thaw a frozen process or rebuild the
/// layer tree, and the view stays out of the hierarchy so it does not keep a
/// second framebuffer. Playing media and in-flight loads are not idle, so they
/// keep running. The user agent stays the system WebKit string.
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
        config.preferences.inactiveSchedulingPolicy = .throttle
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
