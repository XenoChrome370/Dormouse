import Darwin
import Foundation
import WebKit

/// WebKit configuration for every browsing context.
///
/// A page that leaves the window stays loaded. It is detached and, once idle,
/// suspended: compositor surfaces and decoded images go, the document stays,
/// and switching back thaws that same page. There is no spare content process
/// and no connection opened before the navigation that needs it.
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
    private static var pressureSource: DispatchSourceMemoryPressure?
    private static var lastRelief = Date.distantPast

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
        // Suspend releases GPU backing stores once the view is idle and out of
        // the window. It does not destroy the document.
        config.preferences.inactiveSchedulingPolicy = .suspend
        config.mediaTypesRequiringUserActionForPlayback = mediaTypesRequiringUserAction
        config.defaultWebpagePreferences.allowsContentJavaScript = true
    }

    /// Video that starts by itself pins graphics memory, so `.suspend` never
    /// gets an idle page. A video the user starts still plays in the background.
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

    /// Drop legacy storage-policy keys and keep Foundation's cache small.
    /// The content process starts with the first page, not before it.
    static func prepareProcess() {
        guard !didPrepare else { return }
        didPrepare = true
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "WebKitStorageBlockingPolicy")
        defaults.removeObject(forKey: "BlockStoragePolicy")
        defaults.removeObject(forKey: "dormouse.blockThirdPartyCookies")
        let cache = URLCache.shared
        if cache.memoryCapacity > 4 * 1024 * 1024 {
            cache.memoryCapacity = 4 * 1024 * 1024
        }
        installMemoryRelief()
    }

    private static func privateStore() -> WKWebsiteDataStore {
        if let sharedPrivateStore { return sharedPrivateStore }
        let created = WKWebsiteDataStore.nonPersistent()
        sharedPrivateStore = created
        return created
    }

    private static func installMemoryRelief() {
        guard pressureSource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .main
        )
        source.setEventHandler {
            Task { @MainActor in
                relieveMemoryPressure()
            }
        }
        source.resume()
        pressureSource = source
    }

    /// macOS is short on memory. Drop caches and hand free pages back.
    /// Open documents stay loaded; this does not reload a tab.
    private static func relieveMemoryPressure() {
        let now = Date()
        guard now.timeIntervalSince(lastRelief) > 1 else { return }
        lastRelief = now
        var stores = [WKWebsiteDataStore.default()]
        if let sharedPrivateStore {
            stores.append(sharedPrivateStore)
        }
        let types: Set<String> = [WKWebsiteDataTypeMemoryCache]
        for store in stores {
            store.removeData(ofTypes: types, modifiedSince: .distantPast) { }
        }
        URLCache.shared.removeAllCachedResponses()
        FaviconStore.shared.releaseTransportCache()
        _ = malloc_zone_pressure_relief(nil, 0)
    }
}
