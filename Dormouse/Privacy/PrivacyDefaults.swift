import Foundation
import WebKit

/// WebKit defaults for every browsing context.
///
/// The user agent is left unset so sites receive the system WebKit string, the
/// same path Safari uses. Third-party cookie blocking is the one extra policy.
enum PrivacyDefaults {
    /// One ephemeral store shared by all private tabs in the process so cookies
    /// work across private tabs, without touching the default store.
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
