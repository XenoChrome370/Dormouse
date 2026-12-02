import AppKit
import Combine
import Foundation
import SwiftUI
import WebKit

/// Isolated, lazy-initialized Chrome-extension host.
///
/// Startup only parses `manifest.json` and retains light metadata. Background
/// service workers are never spawned. A runtime context is created when the
/// user clicks a toolbar icon, fires a registered shortcut, or (opt-in)
/// navigates to a host that matches an allowed content-script rule.
///
/// Popups and content scripts get a `chrome.*` / `browser.*` polyfill bridged
/// to Swift for storage, messaging, and a thin tabs API.
@MainActor
final class LazyExtensionManager: ObservableObject {
    /// Seconds of idle time before a live runtime is reclaimed.
    static let idleTimeout: TimeInterval = 30

    @Published private(set) var extensions: [ExtensionMetadata] = []
    @Published private(set) var activePopupExtensionID: String?
    /// Set when an extension calls `chrome.action.openPopup` — UI should present it.
    @Published var pendingPopupExtensionID: String?
    @Published var hostActivationGloballyEnabled: Bool {
        didSet {
            guard hostActivationGloballyEnabled != oldValue else { return }
            BrowserPreferences.shared.hostActivationGloballyEnabled = hostActivationGloballyEnabled
            // The per-extension flag is a snapshot from launch. Tearing down the
            // runtime is not enough: the next navigation would inject again.
            for index in extensions.indices {
                extensions[index].hostActivationEnabled = hostActivationGloballyEnabled
            }
            for (id, runtime) in runtimes where id != activePopupExtensionID {
                runtime.teardown()
                runtimes.removeValue(forKey: id)
            }
        }
    }

    let bridge: ExtensionBridge
    let schemeHandler: ExtensionURLSchemeHandler

    private var runtimes: [String: ExtensionRuntime] = [:]
    private var idleReaper: Timer?
    private let searchDirectories: [URL]
    private var disabledIDs: Set<String>

    init(searchDirectories: [URL]? = nil) {
        let bridge = ExtensionBridge()
        let schemeHandler = ExtensionURLSchemeHandler()
        self.bridge = bridge
        self.schemeHandler = schemeHandler
        if let searchDirectories {
            self.searchDirectories = searchDirectories
        } else {
            self.searchDirectories = Self.defaultSearchDirectories()
        }
        self.hostActivationGloballyEnabled = BrowserPreferences.shared.hostActivationGloballyEnabled
        self.disabledIDs = BrowserPreferences.shared.disabledExtensionIDs
        bridge.manager = self
        schemeHandler.manager = self
        startIdleReaper()
    }

    deinit {
        idleReaper?.invalidate()
    }

    // MARK: - Startup (metadata only)

    /// Parse manifests at launch. Does **not** instantiate workers or popups.
    func registerBundledExtensions() {
        reloadInstalled()
    }

    func reloadInstalled() {
        var discovered: [ExtensionMetadata] = []
        let bundledRoot = Bundle.main.resourceURL?
            .appendingPathComponent("Extensions", isDirectory: true)

        for directory in searchDirectories {
            let fm = FileManager.default
            guard let contents = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            let isBundledDir = bundledRoot.map { directory.standardizedFileURL.path.hasPrefix($0.standardizedFileURL.path) } ?? false
            for item in contents {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue else {
                    continue
                }
                if let meta = loadMetadata(from: item, isBundled: isBundledDir) {
                    discovered.append(meta)
                }
            }
        }

        // Prefer user installs over bundled when ids collide.
        var byID: [String: ExtensionMetadata] = [:]
        for meta in discovered where meta.isBundled {
            byID[meta.id] = meta
        }
        for meta in discovered where !meta.isBundled {
            byID[meta.id] = meta
        }

        extensions = byID.values.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    private func loadMetadata(from directory: URL, isBundled: Bool) -> ExtensionMetadata? {
        let manifestURL = directory.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL) else { return nil }

        let decoder = JSONDecoder()
        guard let manifest = try? decoder.decode(ExtensionManifest.self, from: data) else {
            return nil
        }

        let id = directory.lastPathComponent
        return ExtensionMetadata(
            id: id,
            directoryURL: directory,
            manifest: manifest,
            isBundled: isBundled,
            hostActivationEnabled: hostActivationGloballyEnabled,
            isEnabled: !disabledIDs.contains(id)
        )
    }

    func isInstalled(extensionID: String) -> Bool {
        extensions.contains { $0.id == extensionID }
    }

    // MARK: - Install / enable

    @discardableResult
    func install(from url: URL) throws -> ExtensionMetadata {
        let destination = try ExtensionInstaller.install(from: url)
        reloadInstalled()
        guard let meta = extensions.first(where: { $0.directoryURL.standardizedFileURL == destination.standardizedFileURL })
                ?? extensions.first(where: { $0.id == destination.lastPathComponent })
        else {
            throw ExtensionInstaller.InstallError.missingManifest
        }
        return meta
    }

    func uninstall(extensionID: String) throws {
        guard let meta = extensions.first(where: { $0.id == extensionID }) else { return }
        guard !meta.isBundled else {
            throw ExtensionInstaller.InstallError.copyFailed("Bundled extensions cannot be removed.")
        }
        runtimes[extensionID]?.teardown()
        runtimes.removeValue(forKey: extensionID)
        bridge.purgeStorage(extensionID: extensionID)
        try ExtensionInstaller.uninstall(directoryURL: meta.directoryURL)
        disabledIDs.remove(extensionID)
        persistDisabledIDs()
        reloadInstalled()
    }

    func setEnabled(extensionID: String, enabled: Bool) {
        guard let index = extensions.firstIndex(where: { $0.id == extensionID }) else { return }
        extensions[index].isEnabled = enabled
        if enabled {
            disabledIDs.remove(extensionID)
        } else {
            disabledIDs.insert(extensionID)
            if activePopupExtensionID == extensionID {
                activePopupExtensionID = nil
            }
            runtimes[extensionID]?.teardown()
            runtimes.removeValue(forKey: extensionID)
        }
        persistDisabledIDs()
        objectWillChange.send()
    }

    private func persistDisabledIDs() {
        BrowserPreferences.shared.disabledExtensionIDs = disabledIDs
    }

    // MARK: - On-demand activation triggers

    /// User-click trigger: spawn popup UI only.
    @discardableResult
    func activateFromToolbar(extensionID: String) -> WKWebView? {
        guard let meta = extensions.first(where: { $0.id == extensionID }), meta.isEnabled else {
            return nil
        }
        let runtime = runtime(for: meta)
        let webView = runtime.activatePopup()
        activePopupExtensionID = extensionID
        return webView
    }

    /// Command / shortcut trigger. Presents the popup sheet; the sheet activates
    /// the web view when it appears.
    @discardableResult
    func activateFromCommand(shortcut: String) -> Bool {
        let normalized = Self.normalizeShortcut(shortcut)
        guard let meta = extensions.first(where: { ext in
            guard ext.isEnabled else { return false }
            return ext.commands.contains { cmd in
                guard let shortcut = cmd.shortcut else { return false }
                return Self.normalizeShortcut(shortcut) == normalized
            }
        }) else {
            return false
        }
        requestOpenPopup(extensionID: meta.id)
        return true
    }

    /// Match a key event against registered extension commands.
    @discardableResult
    func handleKeyEvent(flags: NSEvent.ModifierFlags, key: String?) -> Bool {
        guard let key, !key.isEmpty else { return false }
        let chord = Self.chordDescription(flags: flags, key: key)
        return activateFromCommand(shortcut: chord)
    }

    /// True when any enabled extension is allowed to inject on navigation.
    var hasHostActivatedExtensions: Bool {
        let enabled = extensions.filter(\.isEnabled)
        return hostActivationGloballyEnabled || enabled.contains(where: \.hostActivationEnabled)
    }

    /// Toolbar-visible extensions (enabled only).
    var toolbarExtensions: [ExtensionMetadata] {
        extensions.filter(\.isEnabled)
    }

    /// Host-rule trigger — content scripts only when explicitly allowed.
    func contentScriptsForNavigation(url: URL) -> [(ExtensionMetadata, [WKUserScript])] {
        guard hasHostActivatedExtensions else { return [] }
        var result: [(ExtensionMetadata, [WKUserScript])] = []
        for meta in extensions where meta.isEnabled {
            let allowed = meta.hostActivationEnabled || hostActivationGloballyEnabled
            guard allowed else { continue }
            let runtime = runtime(for: meta)
            let scripts = runtime.contentScripts(for: url, hostActivationAllowed: true)
            if !scripts.isEmpty {
                result.append((meta, scripts))
            }
        }
        return result
    }

    /// Called when the popup window/popover is dismissed.
    func dismissPopup(extensionID: String? = nil) {
        let id = extensionID ?? activePopupExtensionID
        activePopupExtensionID = nil
        if let id, let runtime = runtimes[id] {
            runtime.noteInteraction()
        }
    }

    func setHostActivation(extensionID: String, enabled: Bool) {
        guard let index = extensions.firstIndex(where: { $0.id == extensionID }) else { return }
        extensions[index].hostActivationEnabled = enabled
        if !enabled, let runtime = runtimes[extensionID], runtime.popupWebView == nil {
            runtime.teardown()
            runtimes.removeValue(forKey: extensionID)
        }
    }

    func setBadgeText(extensionID: String, text: String?) {
        guard let index = extensions.firstIndex(where: { $0.id == extensionID }) else { return }
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        extensions[index].badgeText = (trimmed?.isEmpty == false) ? trimmed : nil
        objectWillChange.send()
    }

    func setActionTitle(extensionID: String, title: String) {
        // Titles are display-only for help text; store via badge-less title override not needed.
        _ = extensionID
        _ = title
    }

    func requestOpenPopup(extensionID: String) {
        pendingPopupExtensionID = extensionID
    }

    func resourceURL(extensionID: String, path: String) -> URL? {
        guard let meta = extensions.first(where: { $0.id == extensionID }) else { return nil }
        guard let url = ExtensionPath.fileURL(root: meta.directoryURL, relativePath: path) else {
            return nil
        }
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - Messaging / tabs (Chrome API)

    func deliverRuntimeMessage(
        from senderID: String,
        to targetID: String,
        message: Any,
        excluding sourceWebView: WKWebView?
    ) async -> Any {
        let messageJSON = Self.jsonString(message)
        let senderJSON = Self.jsonString(["id": senderID])
        var delivered = false

        if let runtime = runtimes[targetID] {
            if await runtime.deliverMessageToPopup(messageJSON, senderJSON: senderJSON) {
                delivered = true
            }
        }

        if let tabs = FocusedBrowser.tabs {
            if await tabs.deliverExtensionMessage(
                extensionID: targetID,
                messageJSON: messageJSON,
                senderJSON: senderJSON,
                excluding: sourceWebView
            ) {
                delivered = true
            }
        }

        return delivered ? NSNull() : NSNull()
    }

    func deliverTabMessage(extensionID: String, tabID: UUID, message: Any) async -> Any {
        let messageJSON = Self.jsonString(message)
        let senderJSON = Self.jsonString(["id": extensionID])
        guard let tabs = FocusedBrowser.tabs else { return NSNull() }
        _ = await tabs.deliverExtensionMessage(
            extensionID: extensionID,
            messageJSON: messageJSON,
            senderJSON: senderJSON,
            onlyTabID: tabID
        )
        return NSNull()
    }

    func queryTabs(queryInfo: [String: Any]) -> [[String: Any]] {
        guard let tabs = FocusedBrowser.tabs else { return [] }
        var snapshots = tabs.extensionTabSnapshots()
        if let active = queryInfo["active"] as? Bool {
            snapshots = snapshots.filter { ($0["active"] as? Bool) == active }
        }
        if let currentWindow = queryInfo["currentWindow"] as? Bool, currentWindow {
            // Single-window shell — all tabs are current window.
        }
        if let url = queryInfo["url"] as? String {
            snapshots = snapshots.filter {
                HostMatcher.matches(pattern: url, url: ($0["url"] as? String) ?? "")
            }
        } else if let urls = queryInfo["url"] as? [String] {
            snapshots = snapshots.filter { snap in
                let value = (snap["url"] as? String) ?? ""
                return urls.contains { HostMatcher.matches(pattern: $0, url: value) }
            }
        }
        return snapshots
    }

    func tabSnapshot(id: UUID) -> [String: Any]? {
        FocusedBrowser.tabs?.extensionTabSnapshots().first { ($0["id"] as? String) == id.uuidString }
    }

    func createTab(properties: [String: Any]) -> [String: Any] {
        guard let tabs = FocusedBrowser.tabs else { return [:] }
        let urlString = properties["url"] as? String
        let url = urlString.flatMap(URL.init(string:))
        let created = tabs.newTab(url: url, focusOmnibox: url == nil, showStartPage: url == nil)
        return [
            "id": created.id.uuidString,
            "url": created.url?.absoluteString as Any,
            "title": created.title,
            "active": true,
            "windowId": 1
        ]
    }

    func updateTab(id: UUID, properties: [String: Any]) throws -> [String: Any] {
        guard let tabs = FocusedBrowser.tabs else { throw ExtensionBridge.BridgeError.tabNotFound }
        if let active = properties["active"] as? Bool, active {
            tabs.selectTab(id)
        }
        if let urlString = properties["url"] as? String {
            if let webView = tabs.webView(for: id) {
                tabs.navigate(webView, tabID: id, to: urlString)
            }
        }
        guard let snap = tabSnapshot(id: id) else { throw ExtensionBridge.BridgeError.tabNotFound }
        return snap
    }

    // MARK: - Runtime bookkeeping

    private func runtime(for meta: ExtensionMetadata) -> ExtensionRuntime {
        if let existing = runtimes[meta.id] {
            return existing
        }
        let created = ExtensionRuntime(metadata: meta, bridge: bridge, schemeHandler: schemeHandler)
        runtimes[meta.id] = created
        return created
    }

    func runtimeState(for extensionID: String) -> ExtensionRuntime.State {
        runtimes[extensionID]?.state ?? .dormant
    }

    /// Content-script bridge. The page world is the site's own JavaScript, so the
    /// handler lives in a per-extension `WKContentWorld` instead.
    func installContentWorldBridge(on controller: WKUserContentController, extensionID: String) {
        let world = Self.contentWorld(for: extensionID)
        let name = ChromeAPIPolyfill.messageHandlerName
        controller.removeScriptMessageHandler(forName: name, contentWorld: world)
        controller.addScriptMessageHandler(bridge, contentWorld: world, name: name)
    }

    static func contentWorld(for extensionID: String) -> WKContentWorld {
        WKContentWorld.world(name: "dormouse-extension-\(extensionID)")
    }

    func installSchemeHandler(on configuration: WKWebViewConfiguration) {
        if configuration.urlSchemeHandler(forURLScheme: "dormouse-extension") == nil {
            configuration.setURLSchemeHandler(schemeHandler, forURLScheme: "dormouse-extension")
        }
    }

    // MARK: - Idle reclamation

    private func startIdleReaper() {
        idleReaper = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.reclaimIdleRuntimes()
            }
        }
    }

    private func reclaimIdleRuntimes() {
        let idleIDs = runtimes.compactMap { id, runtime -> String? in
            if id == activePopupExtensionID { return nil }
            return runtime.isIdlePastTimeout ? id : nil
        }
        for id in idleIDs {
            runtimes[id]?.teardown()
            runtimes.removeValue(forKey: id)
        }
    }

    /// Force-destroy every live context (e.g. on quit).
    func teardownAll() {
        activePopupExtensionID = nil
        for runtime in runtimes.values {
            runtime.teardown()
        }
        runtimes.removeAll()
    }

    // MARK: - Paths / shortcut helpers

    private static func defaultSearchDirectories() -> [URL] {
        var dirs: [URL] = []
        if let bundled = Bundle.main.resourceURL?
            .appendingPathComponent("Extensions", isDirectory: true)
        {
            dirs.append(bundled)
        }
        dirs.append(ExtensionInstaller.userExtensionsDirectory)
        return dirs
    }

    static func normalizeShortcut(_ shortcut: String) -> String {
        shortcut
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "command", with: "cmd")
            .replacingOccurrences(of: "⌘", with: "cmd")
            .replacingOccurrences(of: "⇧", with: "shift")
            .replacingOccurrences(of: "⌥", with: "alt")
            .replacingOccurrences(of: "option", with: "alt")
            .replacingOccurrences(of: "control", with: "ctrl")
            .replacingOccurrences(of: "⌃", with: "ctrl")
    }

    static func chordDescription(flags: NSEvent.ModifierFlags, key: String) -> String {
        var parts: [String] = []
        if flags.contains(.command) { parts.append("cmd") }
        if flags.contains(.shift) { parts.append("shift") }
        if flags.contains(.option) { parts.append("alt") }
        if flags.contains(.control) { parts.append("ctrl") }
        parts.append(key.lowercased())
        return parts.joined(separator: "+")
    }

    static func jsonString(_ value: Any) -> String {
        if value is NSNull { return "null" }
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]),
           let string = String(data: data, encoding: .utf8)
        {
            return string
        }
        return "null"
    }
}
