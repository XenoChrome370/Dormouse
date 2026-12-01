import Foundation
import WebKit

/// Live JS execution context for an activated extension.
///
/// Created only after an explicit trigger (toolbar click, shortcut, or opted-in
/// host rule). Destroyed by `LazyExtensionManager` after the idle timeout.
@MainActor
final class ExtensionRuntime {
    enum State: Equatable {
        case dormant
        case activating
        case active
        case tearingDown
    }

    let metadata: ExtensionMetadata
    private(set) var state: State = .dormant
    private(set) var lastInteraction: Date = .distantPast

    /// Isolated WKWebView used solely for the extension popup / options page.
    private(set) var popupWebView: WKWebView?
    private var contentScriptUserScripts: [WKUserScript] = []

    init(metadata: ExtensionMetadata) {
        self.metadata = metadata
    }

    // MARK: - Activation

    /// Spawn the popup UI. No background service worker is started.
    @discardableResult
    func activatePopup() -> WKWebView {
        lastInteraction = .now
        state = .activating

        if let existing = popupWebView {
            state = .active
            return existing
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")

        if let relative = metadata.popupRelativePath {
            let popupURL = metadata.directoryURL.appendingPathComponent(relative)
            webView.loadFileURL(popupURL, allowingReadAccessTo: metadata.directoryURL)
        }

        popupWebView = webView
        state = .active
        return webView
    }

    /// Build content-script user scripts for a matching page.
    /// Called only when host-rule activation is explicitly enabled.
    func contentScripts(for url: URL) -> [WKUserScript] {
        lastInteraction = .now
        guard metadata.hostActivationEnabled else { return [] }

        let href = url.absoluteString
        var scripts: [WKUserScript] = []

        for entry in metadata.contentScripts {
            guard entry.matches.contains(where: { HostMatcher.matches(pattern: $0, url: href) }) else {
                continue
            }
            for file in entry.js ?? [] {
                let scriptURL = metadata.directoryURL.appendingPathComponent(file)
                guard let source = try? String(contentsOf: scriptURL, encoding: .utf8) else {
                    continue
                }
                let injectionTime: WKUserScriptInjectionTime =
                    (entry.runAt == "document_start") ? .atDocumentStart : .atDocumentEnd
                let userScript = WKUserScript(
                    source: source,
                    injectionTime: injectionTime,
                    forMainFrameOnly: !(entry.allFrames ?? false)
                )
                scripts.append(userScript)
            }
        }

        contentScriptUserScripts = scripts
        if !scripts.isEmpty {
            state = .active
        }
        return scripts
    }

    func noteInteraction() {
        lastInteraction = .now
    }

    // MARK: - Teardown

    /// Destroy the JS context and release associated memory.
    func teardown() {
        state = .tearingDown
        popupWebView?.stopLoading()
        popupWebView?.configuration.userContentController.removeAllUserScripts()
        popupWebView = nil
        contentScriptUserScripts.removeAll()
        state = .dormant
        lastInteraction = .distantPast
    }

    var isIdlePastTimeout: Bool {
        guard state == .active || state == .activating else { return false }
        return Date().timeIntervalSince(lastInteraction) >= LazyExtensionManager.idleTimeout
    }
}

/// Minimal Chrome-compatible match-pattern checker (`*://*.example.com/*`).
enum HostMatcher {
    static func matches(pattern: String, url: String) -> Bool {
        if pattern == "<all_urls>" { return true }

        // Convert match pattern to a simple regex.
        var regex = NSRegularExpression.escapedPattern(for: pattern)
        regex = regex
            .replacingOccurrences(of: "\\*", with: ".*")
        regex = "^\(regex)$"

        guard let expression = try? NSRegularExpression(pattern: regex) else {
            return false
        }
        let range = NSRange(url.startIndex..<url.endIndex, in: url)
        return expression.firstMatch(in: url, range: range) != nil
    }
}
