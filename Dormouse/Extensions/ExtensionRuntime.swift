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

        if let relative = metadata.popupRelativePath,
           let popupURL = ExtensionPath.fileURL(root: metadata.directoryURL, relativePath: relative) {
            webView.loadFileURL(popupURL, allowingReadAccessTo: metadata.directoryURL)
        } else if let options = metadata.optionsRelativePath,
                  let optionsURL = ExtensionPath.fileURL(root: metadata.directoryURL, relativePath: options) {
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
        let world = LazyExtensionManager.contentWorld(for: metadata.id)
        var scripts: [WKUserScript] = []

        let polyfill = ChromeAPIPolyfill.source(extensionID: metadata.id, context: .contentScript)
        scripts.append(
            WKUserScript(source: polyfill, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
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
                        forMainFrameOnly: !(entry.allFrames ?? false),
                        in: world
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
                    WKUserScript(
                        source: source,
                        injectionTime: .atDocumentStart,
                        forMainFrameOnly: !(entry.allFrames ?? false),
                        in: world
                    )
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
        guard let scriptURL = ExtensionPath.fileURL(root: metadata.directoryURL, relativePath: relativePath),
              let source = try? String(contentsOf: scriptURL, encoding: .utf8) else {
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

/// Resolves an extension-relative path and rejects anything outside `root`.
enum ExtensionPath {
    static func fileURL(root: URL, relativePath: String) -> URL? {
        let rootURL = root.standardizedFileURL
        var relative = relativePath.replacingOccurrences(of: "\\", with: "/")
        while relative.hasPrefix("/") {
            relative.removeFirst()
        }
        if relative.isEmpty { return nil }
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        if parts.contains(where: { $0 == ".." }) { return nil }
        let url = rootURL.appendingPathComponent(relative).standardizedFileURL
        let rootPath = rootURL.path
        let path = url.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard path == rootPath || path.hasPrefix(prefix) else { return nil }
        return url
    }
}

/// Chrome match patterns (`*://*.example.com/*`), not a substring search.
///
/// The scheme, host, and path are matched separately. `*` as a scheme is only
/// http/https, an optional port is ignored, and `*.example.com` includes the apex.
enum HostMatcher {
    static func matches(pattern: String, url: String) -> Bool {
        guard let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased() else {
            return false
        }
        if pattern == "<all_urls>" {
            return scheme == "http" || scheme == "https" || scheme == "file"
        }
        guard let parts = parse(pattern) else { return false }
        guard schemeMatches(parts.scheme, scheme) else { return false }
        guard hostMatches(parts.host, parsed.host?.lowercased() ?? "") else { return false }
        return pathMatches(parts.path, pathForMatch(parsed))
    }

    private struct Parts {
        var scheme: String
        var host: String
        var path: String
    }

    private static func parse(_ pattern: String) -> Parts? {
        guard let separator = pattern.range(of: "://") else { return nil }
        let scheme = pattern[..<separator.lowerBound].lowercased()
        let rest = pattern[separator.upperBound...]
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        let host = normalizePatternHost(String(rest[..<slash]).lowercased())
        let path = String(rest[slash...])
        guard !scheme.isEmpty, !host.isEmpty, path.hasPrefix("/") else { return nil }
        return Parts(scheme: scheme, host: host, path: path)
    }

    /// `*://host:8443/path` and `*://[::1]:443/path` match the host alone.
    private static func normalizePatternHost(_ host: String) -> String {
        if host.hasPrefix("[") {
            guard let end = host.firstIndex(of: "]") else { return host }
            let start = host.index(after: host.startIndex)
            guard start < end else { return host }
            return String(host[start..<end])
        }
        guard let colon = host.firstIndex(of: ":") else { return host }
        return String(host[..<colon])
    }

    private static func schemeMatches(_ pattern: String, _ scheme: String) -> Bool {
        if pattern == "*" {
            return scheme == "http" || scheme == "https"
        }
        return pattern == scheme
    }

    private static func hostMatches(_ pattern: String, _ host: String) -> Bool {
        if pattern == "*" { return true }
        if pattern.hasPrefix("*.") {
            let apex = String(pattern.dropFirst(2))
            guard !apex.isEmpty, !apex.contains("*") else { return false }
            return host == apex || host.hasSuffix("." + apex)
        }
        guard !pattern.contains("*") else { return false }
        return host == pattern
    }

    /// Chrome compares the path only. An empty URL path is `/`, and the port is not part of it.
    private static func pathForMatch(_ url: URL) -> String {
        let path = url.path
        return path.isEmpty ? "/" : path
    }

    private static func pathMatches(_ pattern: String, _ path: String) -> Bool {
        var regex = "^"
        for character in pattern {
            if character == "*" {
                regex += ".*"
            } else {
                regex += NSRegularExpression.escapedPattern(for: String(character))
            }
        }
        regex += "$"
        guard let expression = try? NSRegularExpression(pattern: regex) else { return false }
        let range = NSRange(path.startIndex..<path.endIndex, in: path)
        return expression.firstMatch(in: path, options: [], range: range) != nil
    }
}
