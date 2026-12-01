import Combine
import Foundation
import SwiftUI
import WebKit

/// Isolated, lazy-initialized extension manager.
///
/// Startup only parses `manifest.json` and retains light metadata. Background
/// scripts / service workers are never spawned. A runtime context is created
/// only when the user clicks a toolbar icon, fires a registered shortcut, or
/// (opt-in) navigates to a host that matches an allowed content-script rule.
///
/// After a popup/view closes, the JS context is destroyed following
/// `idleTimeout` seconds of inactivity.
@MainActor
final class LazyExtensionManager: ObservableObject {
    /// Seconds of idle time before a live runtime is reclaimed.
    static let idleTimeout: TimeInterval = 60

    @Published private(set) var extensions: [ExtensionMetadata] = []
    @Published private(set) var activePopupExtensionID: String?
    @Published var hostActivationGloballyEnabled: Bool {
        didSet {
            guard hostActivationGloballyEnabled != oldValue else { return }
            BrowserPreferences.shared.hostActivationGloballyEnabled = hostActivationGloballyEnabled
            // Drop cached runtimes so the next navigation picks up the new flag.
            for (id, runtime) in runtimes where id != activePopupExtensionID {
                runtime.teardown()
                runtimes.removeValue(forKey: id)
            }
        }
    }

    private var runtimes: [String: ExtensionRuntime] = [:]
    private var idleReaper: Timer?
    private let searchDirectories: [URL]

    init(searchDirectories: [URL]? = nil) {
        if let searchDirectories {
            self.searchDirectories = searchDirectories
        } else {
            self.searchDirectories = Self.defaultSearchDirectories()
        }
        self.hostActivationGloballyEnabled = BrowserPreferences.shared.hostActivationGloballyEnabled
        startIdleReaper()
    }

    deinit {
        idleReaper?.invalidate()
    }

    // MARK: - Startup (metadata only)

    /// Parse manifests at launch. Does **not** instantiate workers or popups.
    func registerBundledExtensions() {
        var discovered: [ExtensionMetadata] = []

        for directory in searchDirectories {
            let fm = FileManager.default
            guard let contents = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for item in contents {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue else {
                    continue
                }
                if let meta = loadMetadata(from: item) {
                    discovered.append(meta)
                }
            }
        }

        extensions = discovered.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private func loadMetadata(from directory: URL) -> ExtensionMetadata? {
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
            hostActivationEnabled: hostActivationGloballyEnabled
        )
    }

    // MARK: - On-demand activation triggers

    /// User-click trigger: spawn popup UI only.
    @discardableResult
    func activateFromToolbar(extensionID: String) -> WKWebView? {
        guard let meta = extensions.first(where: { $0.id == extensionID }) else {
            return nil
        }
        let runtime = runtime(for: meta)
        let webView = runtime.activatePopup()
        activePopupExtensionID = extensionID
        return webView
    }

    /// Command / shortcut trigger.
    @discardableResult
    func activateFromCommand(shortcut: String) -> WKWebView? {
        let normalized = shortcut.lowercased()
        guard let meta = extensions.first(where: { ext in
            ext.commands.contains { ($0.shortcut ?? "").lowercased() == normalized }
        }) else {
            return nil
        }
        return activateFromToolbar(extensionID: meta.id)
    }

    /// True when any extension is allowed to inject on navigation.
    var hasHostActivatedExtensions: Bool {
        hostActivationGloballyEnabled || extensions.contains(where: \.hostActivationEnabled)
    }

    /// Host-rule trigger — content scripts only when explicitly allowed.
    func contentScriptsForNavigation(url: URL) -> [(ExtensionMetadata, [WKUserScript])] {
        guard hasHostActivatedExtensions else { return [] }
        var result: [(ExtensionMetadata, [WKUserScript])] = []
        for meta in extensions {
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
        // Do not tear down immediately — idle reaper reclaims after 60s.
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

    // MARK: - Runtime bookkeeping

    private func runtime(for meta: ExtensionMetadata) -> ExtensionRuntime {
        if let existing = runtimes[meta.id] {
            return existing
        }
        let created = ExtensionRuntime(metadata: meta)
        runtimes[meta.id] = created
        return created
    }

    func runtimeState(for extensionID: String) -> ExtensionRuntime.State {
        runtimes[extensionID]?.state ?? .dormant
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
            // Keep the currently visible popup alive.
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

    // MARK: - Paths

    private static func defaultSearchDirectories() -> [URL] {
        var dirs: [URL] = []
        if let bundled = Bundle.main.resourceURL?
            .appendingPathComponent("Extensions", isDirectory: true)
        {
            dirs.append(bundled)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("Dormouse/Extensions", isDirectory: true)
        if let support {
            try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            dirs.append(support)
        }
        return dirs
    }
}
