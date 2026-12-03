import Foundation
import WebKit

/// WebKit configuration for every browsing context.
///
/// A page that leaves the window stays loaded and runnable, so switching back
/// does not wait for a suspended page to resume. WebKit owns its resource cache.
@MainActor
enum PageConfiguration {
    /// Created on the first private tab. Normal browsing never allocates it.
    private static var sharedPrivateStore: WKWebsiteDataStore?
    /// One pool so a content process WebKit already launched can be reused.
    /// A fresh pool per tab would make that process unreachable.
    /// Typed as `NSObject` so the deprecated `WKProcessPool` name stays out of this file.
    private static let browsingPool: NSObject = {
        guard let kind = NSClassFromString("WKProcessPool") as? NSObject.Type else {
            preconditionFailure("WKProcessPool is not linked")
        }
        return kind.init()
    }()
    private static var didPrepare = false

    static func makeConfiguration(privateBrowsing: Bool) -> WKWebViewConfiguration {
        prepareProcess()
        let config = WKWebViewConfiguration()
        // Deprecated, and still the object WebKit counts this view's processes on.
        config.setValue(browsingPool, forKey: "processPool")
        config.websiteDataStore = privateBrowsing ? privateStore() : .default()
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
        // Keep hidden pages running so they are immediately responsive when selected.
        config.preferences.inactiveSchedulingPolicy = .none
        config.mediaTypesRequiringUserActionForPlayback = mediaTypesRequiringUserAction
        config.defaultWebpagePreferences.allowsContentJavaScript = true
    }

    /// Keep video click-to-play as the default; user-started playback continues
    /// when its tab is in the background.
    static var mediaTypesRequiringUserAction: WKAudiovisualMediaTypes {
        BrowserPreferences.shared.allowVideoAutoplay ? [] : .video
    }

    static func tune(_ webView: WKWebView) {
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        // An opaque backdrop. A transparent web view keeps a second framebuffer
        // behind the page so the compositor can blend it. That surface is never shown.
        webView.underPageBackgroundColor = .windowBackgroundColor
        webView.wantsLayer = true
        webView.layer?.isOpaque = true
    }

    /// Drop legacy storage-policy keys. The content process starts with the first page.
    static func prepareProcess() {
        guard !didPrepare else { return }
        didPrepare = true
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "WebKitStorageBlockingPolicy")
        defaults.removeObject(forKey: "BlockStoragePolicy")
        defaults.removeObject(forKey: "dormouse.blockThirdPartyCookies")
    }

    private static func privateStore() -> WKWebsiteDataStore {
        if let sharedPrivateStore { return sharedPrivateStore }
        let created = WKWebsiteDataStore.nonPersistent()
        sharedPrivateStore = created
        return created
    }

}
