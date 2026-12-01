import Foundation
import WebKit

/// Compiles EasyList / EasyPrivacy / uBlock filters via the Rust core and
/// installs them as native `WKContentRuleList` objects — blocking happens in
/// WebKit's C++ network stack, not via persistent JS interception.
@MainActor
final class ContentRuleStore: ObservableObject {
    static let shared = ContentRuleStore()

    static let listIdentifier = "app.dormouse.blocking"

    @Published private(set) var isReady = false
    @Published private(set) var lastError: String?
    @Published private(set) var ruleList: WKContentRuleList?
    @Published private(set) var cosmeticCSS: String = ""

    private let store = WKContentRuleListStore.default()

    private init() {}

    /// Load bundled filter lists, compile through Rust, and install into WebKit.
    func prepare() async {
        do {
            let filterText = try Self.loadBundledFilters()
            let json = try await Task.detached(priority: .userInitiated) {
                try RustBridge.compileContentRules(filterText)
            }.value
            let css = try await Task.detached(priority: .userInitiated) {
                try RustBridge.compileCosmeticCSS(filterText)
            }.value

            let compiled = try await compileRuleList(json: json)
            self.ruleList = compiled
            self.cosmeticCSS = css
            self.isReady = true
            self.lastError = nil
        } catch {
            self.lastError = error.localizedDescription
            self.isReady = false
        }
    }

    /// Attach the compiled rule list + cosmetic document-start CSS to a configuration.
    func apply(to configuration: WKWebViewConfiguration) {
        let controller = configuration.userContentController
        if let ruleList {
            controller.add(ruleList)
        }
        if !cosmeticCSS.isEmpty {
            let script = WKUserScript(
                source: Self.wrapCosmeticInjection(cosmeticCSS),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            )
            controller.addUserScript(script)
        }
    }

    // MARK: - Internals

    private func compileRuleList(json: String) async throws -> WKContentRuleList {
        try await withCheckedThrowingContinuation { continuation in
            store?.compileContentRuleList(
                forIdentifier: Self.listIdentifier,
                encodedContentRuleList: json
            ) { list, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let list {
                    continuation.resume(returning: list)
                } else {
                    continuation.resume(throwing: ContentRuleError.compilationReturnedNil)
                }
            }
        }
    }

    private static func loadBundledFilters() throws -> String {
        let names = ["easylist", "easyprivacy", "ublock-filters"]
        var combined = ""
        var found = 0

        for name in names {
            if let url = Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: "Filters")
                ?? Bundle.main.url(forResource: name, withExtension: "txt")
            {
                let text = try String(contentsOf: url, encoding: .utf8)
                combined.append(text)
                combined.append("\n")
                found += 1
            }
        }

        // Fallback sample so the app boots without full lists checked in.
        if found == 0 {
            if let sample = Bundle.main.url(forResource: "sample-filters", withExtension: "txt", subdirectory: "Filters")
                ?? Bundle.main.url(forResource: "sample-filters", withExtension: "txt")
            {
                combined = try String(contentsOf: sample, encoding: .utf8)
            } else {
                combined = Self.embeddedSampleFilters
            }
        }

        return combined
    }

    /// Inject cosmetics before first paint without relying on extension content scripts.
    private static func wrapCosmeticInjection(_ css: String) -> String {
        let escaped = css
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "$", with: "\\$")
        return """
        (function() {
          if (window.__dormouseCosmetics) return;
          window.__dormouseCosmetics = true;
          const style = document.createElement('style');
          style.type = 'text/css';
          style.setAttribute('data-dormouse', 'cosmetics');
          style.appendChild(document.createTextNode(`\(escaped)`));
          (document.documentElement || document.head || document).appendChild(style);
        })();
        """
    }

    static let embeddedSampleFilters = """
    ! Dormouse embedded sample filters (replace with full EasyList / EasyPrivacy / uBO)
    ||doubleclick.net^$third-party
    ||googlesyndication.com^$third-party
    ||googletagmanager.com^$third-party
    ||facebook.net^$third-party
    ||scorecardresearch.com^
    ||adservice.google.com^
    ##.adsbygoogle
    ##.ad-banner
    ##.sponsored-content
    ##[id^="google_ads_"]
    """
}

enum ContentRuleError: LocalizedError {
    case compilationReturnedNil

    var errorDescription: String? {
        "WKContentRuleListStore returned nil without an error"
    }
}
