import Foundation
import WebKit

/// Privacy & anti-fingerprinting defaults applied to every browsing context.
enum PrivacyDefaults {
    /// Safari-like UA without a product token that itself becomes a fingerprint.
    static let sanitizedUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    /// One ephemeral store shared by all private tabs in the process so cookies
    /// work across private tabs the way users expect, without touching the default store.
    private static let sharedPrivateStore = WKWebsiteDataStore.nonPersistent()

    static func makeConfiguration(privateBrowsing: Bool) -> WKWebViewConfiguration {
        let defaults = UserDefaults.standard
        let blockThirdParty: Bool
        if defaults.object(forKey: "dormouse.blockThirdPartyCookies") == nil {
            blockThirdParty = true
        } else {
            blockThirdParty = defaults.bool(forKey: "dormouse.blockThirdPartyCookies")
        }
        applyCookiePolicy(blockThirdParty)
        let config = WKWebViewConfiguration()

        config.websiteDataStore = privateBrowsing
            ? sharedPrivateStore
            : .default()

        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.isElementFullscreenEnabled = true
        // Popups still require createWebViewWith; this only allows JS-initiated ones after a gesture.
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.mediaTypesRequiringUserActionForPlayback = []

        if #available(macOS 14.0, *) {
            config.upgradeKnownHostsToHTTPS = true
        }

        config.allowsAirPlayForMediaPlayback = true
        return config
    }

    /// Prefer WebKit's third-party storage blocking when the setting is on.
    static func applyCookiePolicy(_ blockThirdParty: Bool) {
        UserDefaults.standard.set(blockThirdParty, forKey: "WebKitStorageBlockingPolicy")
        UserDefaults.standard.set(blockThirdParty ? 1 : 0, forKey: "BlockStoragePolicy")
    }
}
