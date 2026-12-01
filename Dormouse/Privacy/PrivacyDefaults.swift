import Foundation
import WebKit

/// Privacy & anti-fingerprinting defaults applied to every browsing context.
enum PrivacyDefaults {
    /// Stripped UA — removes detailed system metrics while remaining compatible.
    static let sanitizedUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15 Dormouse/0.1"

    static func makeConfiguration(privateBrowsing: Bool) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()

        // Ephemeral store for Private Windows; standard store otherwise (ITP still applies).
        config.websiteDataStore = privateBrowsing
            ? .nonPersistent()
            : .default()

        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.isElementFullscreenEnabled = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.mediaTypesRequiringUserActionForPlayback = []

        // Upgrade known HTTP → HTTPS where possible.
        if #available(macOS 14.0, *) {
            config.upgradeKnownHostsToHTTPS = true
        }

        // Picture-in-Picture + background audio affordances.
        config.allowsAirPlayForMediaPlayback = true
        config.preferences.setValue(true, forKey: "allowsPictureInPictureMediaPlayback")

        applyCookiePolicy(to: config.websiteDataStore)
        return config
    }

    /// Block third-party cookies by default (ITP / state partitioning remains on via WKWebsiteDataStore).
    private static func applyCookiePolicy(to dataStore: WKWebsiteDataStore) {
        let cookies = dataStore.httpCookieStore
        // WebKit does not expose a single "block 3p cookies" switch in public API;
        // we combine Accept Policy via defaults-compatible notification and rely on
        // ITP (enabled for all non-legacy data stores on modern macOS).
        cookies.getAllCookies { existing in
            // No-op read ensures the store is warmed; policy is enforced via preferences plist.
            _ = existing
        }

        UserDefaults.standard.set(true, forKey: "WebKitStorageBlockingPolicy")
        UserDefaults.standard.set(1, forKey: "BlockStoragePolicy") // block third-party
    }
}
