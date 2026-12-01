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
    private var scriptSourceCache: [String: String] = [:]
    private var scriptsByPage: [String: [WKUserScript]] = [:]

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
    func contentScripts(for url: URL, hostActivationAllowed: Bool = false) -> [WKUserScript] {
        lastInteraction = .now
        guard hostActivationAllowed || metadata.hostActivationEnabled else { return [] }

        let pageKey = "\(url.scheme ?? "")://\(url.host ?? "")\(url.path)"
        if let cached = scriptsByPage[pageKey] {
            return cached
        }

        let href = url.absoluteString
        var scripts: [WKUserScript] = []

        for entry in metadata.contentScripts {
            guard entry.matches.contains(where: { HostMatcher.matches(pattern: $0, url: href) }) else {
                continue
            }
            for file in entry.js ?? [] {
                guard let source = scriptSource(file) else { continue }
                let injectionTime: WKUserScriptInjectionTime =
                    entry.runAt == "document_start" ? .atDocumentStart : .atDocumentEnd
                let userScript = WKUserScript(
                    source: source,
                    injectionTime: injectionTime,
                    forMainFrameOnly: !(entry.allFrames ?? false)
                )
                scripts.append(userScript)
            }
            // CSS content scripts → document-start style injection (same path as cosmetics).
            for file in entry.css ?? [] {
                guard let css = scriptSource(file) else { continue }
                let escaped = css
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "`", with: "\\`")
                    .replacingOccurrences(of: "$", with: "\\$")
                let source = """
                (function(){
                  const s=document.createElement('style');
                  s.setAttribute('data-dormouse-ext','\(metadata.id)');
                  s.textContent=`\(escaped)`;
                  (document.documentElement||document.head||document).appendChild(s);
                })();
                """
                scripts.append(
                    WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: !(entry.allFrames ?? false))
                )
            }
        }

        contentScriptUserScripts = scripts
        scriptsByPage[pageKey] = scripts
        if !scripts.isEmpty {
            state = .active
        }
        return scripts
    }

    private func scriptSource(_ relativePath: String) -> String? {
        if let cached = scriptSourceCache[relativePath] {
            return cached
        }
        let scriptURL = metadata.directoryURL.appendingPathComponent(relativePath)
        guard let source = try? String(contentsOf: scriptURL, encoding: .utf8) else {
            return nil
        }
        scriptSourceCache[relativePath] = source
        return source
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
        scriptSourceCache.removeAll()
        scriptsByPage.removeAll()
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
    private static let lock = NSLock()
    private static var cache: [String: NSRegularExpression] = [:]

    static func matches(pattern: String, url: String) -> Bool {
        if pattern == "<all_urls>" { return true }
        guard let expression = compiled(pattern) else { return false }
        let range = NSRange(url.startIndex..<url.endIndex, in: url)
        return expression.firstMatch(in: url, options: [], range: range) != nil
    }

    private static func compiled(_ pattern: String) -> NSRegularExpression? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[pattern] {
            return cached
        }
        // `*.example.com` should also match the apex host.
        var normalized = pattern.replacingOccurrences(of: "://*.", with: "://(*.)?")
        var regex = NSRegularExpression.escapedPattern(for: normalized)
        regex = regex.replacingOccurrences(of: "\\(\\*\\.\\)\\?", with: "([^/]+\\.)?")
        regex = regex.replacingOccurrences(of: "\\*", with: ".*")
        regex = "^\(regex)$"
        guard let expression = try? NSRegularExpression(pattern: regex, options: [.caseInsensitive]) else {
            return nil
        }
        cache[pattern] = expression
        return expression
    }
}
