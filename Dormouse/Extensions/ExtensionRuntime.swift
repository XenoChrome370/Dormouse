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
    private var scriptSourceCache: [String: String] = [:]
    /// Page URL → scripts. LRU-capped so long sessions do not retain every origin.
    private var scriptsByPage: [String: [WKUserScript]] = [:]
    private var scriptsByPageOrder: [String] = []
    private static let scriptsByPageLimit = 24
    private weak var bridge: ExtensionBridge?
    private weak var schemeHandler: ExtensionURLSchemeHandler?

    init(metadata: ExtensionMetadata, bridge: ExtensionBridge, schemeHandler: ExtensionURLSchemeHandler) {
        self.metadata = metadata
        self.bridge = bridge
        self.schemeHandler = schemeHandler
    }

    // MARK: - Activation

    /// Spawn the popup UI with a Chrome API polyfill. No service worker is started.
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
        if let schemeHandler {
            config.setURLSchemeHandler(schemeHandler, forURLScheme: "dormouse-extension")
        }

        let controller = config.userContentController
        if let bridge {
            controller.addScriptMessageHandler(bridge, contentWorld: .page, name: ChromeAPIPolyfill.messageHandlerName)
        }
        let polyfill = ChromeAPIPolyfill.source(extensionID: metadata.id, context: .popup)
        controller.addUserScript(
            WKUserScript(source: polyfill, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )

        let webView = WKWebView(frame: .zero, configuration: config)

        if let relative = metadata.popupRelativePath {
            let popupURL = metadata.directoryURL.appendingPathComponent(relative)
            webView.loadFileURL(popupURL, allowingReadAccessTo: metadata.directoryURL)
        } else if let options = metadata.optionsRelativePath {
            let optionsURL = metadata.directoryURL.appendingPathComponent(options)
            webView.loadFileURL(optionsURL, allowingReadAccessTo: metadata.directoryURL)
        }

        popupWebView = webView
        state = .active
        return webView
    }

    /// Build content-script user scripts for a matching page (polyfill + files).
    func contentScripts(for url: URL, hostActivationAllowed: Bool = false) -> [WKUserScript] {
        lastInteraction = .now
        guard hostActivationAllowed || metadata.hostActivationEnabled else { return [] }
        guard metadata.isEnabled else { return [] }

        let pageKey = "\(url.scheme ?? "")://\(url.host ?? "")\(url.path)"
        if let cached = scriptsByPage[pageKey] {
            return cached
        }

        let href = url.absoluteString
        var scripts: [WKUserScript] = []

        let polyfill = ChromeAPIPolyfill.source(extensionID: metadata.id, context: .contentScript)
        scripts.append(
            WKUserScript(source: polyfill, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )

        for entry in metadata.contentScripts {
            guard entry.matches.contains(where: { HostMatcher.matches(pattern: $0, url: href) }) else {
                continue
            }
            if let excludes = entry.excludeMatches,
               excludes.contains(where: { HostMatcher.matches(pattern: $0, url: href) })
            {
                continue
            }
            let injectionTime = Self.injectionTime(for: entry.runAt)
            for file in entry.js ?? [] {
                guard let source = scriptSource(file) else { continue }
                scripts.append(
                    WKUserScript(
                        source: source,
                        injectionTime: injectionTime,
                        forMainFrameOnly: !(entry.allFrames ?? false)
                    )
                )
            }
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

        // Only keep the polyfill if at least one script/css matched.
        if scripts.count == 1 {
            scripts = []
        }

        rememberScripts(pageKey, scripts)
        if !scripts.isEmpty {
            state = .active
        }
        return scripts
    }

    private func rememberScripts(_ pageKey: String, _ scripts: [WKUserScript]) {
        if scriptsByPage[pageKey] == nil {
            scriptsByPageOrder.append(pageKey)
        }
        scriptsByPage[pageKey] = scripts
        while scriptsByPageOrder.count > Self.scriptsByPageLimit {
            let evicted = scriptsByPageOrder.removeFirst()
            scriptsByPage.removeValue(forKey: evicted)
        }
    }

    private static func injectionTime(for runAt: String?) -> WKUserScriptInjectionTime {
        switch runAt {
        case "document_start":
            return .atDocumentStart
        default:
            // document_end / document_idle — WebKit has no idle hook; end is closest.
            return .atDocumentEnd
        }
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

    /// Deliver a runtime message into the popup page, if live.
    @discardableResult
    func deliverMessageToPopup(_ messageJSON: String, senderJSON: String) async -> Bool {
        guard let popupWebView else { return false }
        let script = """
        (function(){
          try {
            if (typeof globalThis.__dormouseDeliverMessage === 'function') {
              return !!globalThis.__dormouseDeliverMessage(\(messageJSON), \(senderJSON));
            }
          } catch (e) { console.error(e); }
          return false;
        })();
        """
        do {
            let result = try await popupWebView.evaluateJavaScript(script)
            noteInteraction()
            return (result as? Bool) ?? false
        } catch {
            return false
        }
    }

    // MARK: - Teardown

    /// Destroy the JS context and release associated memory.
    func teardown() {
        state = .tearingDown
        if let popupWebView {
            popupWebView.stopLoading()
            popupWebView.configuration.userContentController.removeAllUserScripts()
            popupWebView.configuration.userContentController
                .removeScriptMessageHandler(forName: ChromeAPIPolyfill.messageHandlerName)
        }
        popupWebView = nil
        scriptSourceCache.removeAll(keepingCapacity: false)
        scriptsByPage.removeAll(keepingCapacity: false)
        scriptsByPageOrder.removeAll(keepingCapacity: false)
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
    private static var cacheOrder: [String] = []
    private static let cacheLimit = 64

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
        let normalized = pattern.replacingOccurrences(of: "://*.", with: "://(*.)?")
        var regex = NSRegularExpression.escapedPattern(for: normalized)
        regex = regex.replacingOccurrences(of: "\\(\\*\\.\\)\\?", with: "([^/]+\\.)?")
        regex = regex.replacingOccurrences(of: "\\*", with: ".*")
        regex = "^\(regex)$"
        guard let expression = try? NSRegularExpression(pattern: regex, options: [.caseInsensitive]) else {
            return nil
        }
        cache[pattern] = expression
        cacheOrder.append(pattern)
        while cacheOrder.count > cacheLimit {
            let evicted = cacheOrder.removeFirst()
            cache.removeValue(forKey: evicted)
        }
        return expression
    }
}
