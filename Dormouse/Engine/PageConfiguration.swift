import Foundation
import WebKit

/// WebKit configuration for every browsing context.
///
/// The user agent is left unset so sites receive the system WebKit string, the
/// same path Safari uses. Storage policy is WebKit's own default.
enum PageConfiguration {
    /// One ephemeral store shared by private tabs in the process so cookies
    /// work across those tabs, without touching the default store.
    private static let sharedPrivateStore = WKWebsiteDataStore.nonPersistent()
    private static var didClearLegacyStoragePolicy = false

    static func makeConfiguration(privateBrowsing: Bool) -> WKWebViewConfiguration {
        clearLegacyStoragePolicy()
        let config = WKWebViewConfiguration()

        config.websiteDataStore = privateBrowsing
            ? sharedPrivateStore
            : .default()

        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.isElementFullscreenEnabled = true
        // Popups still require createWebViewWith; this only allows JS-initiated ones after a gesture.
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        if #available(macOS 14.0, *) {
            config.upgradeKnownHostsToHTTPS = true
        }

        config.allowsAirPlayForMediaPlayback = true
        return config
    }

    /// Older builds forced third-party storage blocking through WebKit defaults.
    /// Drop those keys so this process uses WebKit's own policy.
    static func clearLegacyStoragePolicy() {
        guard !didClearLegacyStoragePolicy else { return }
        didClearLegacyStoragePolicy = true
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "WebKitStorageBlockingPolicy")
        defaults.removeObject(forKey: "BlockStoragePolicy")
        defaults.removeObject(forKey: "dormouse.blockThirdPartyCookies")
    }
}
