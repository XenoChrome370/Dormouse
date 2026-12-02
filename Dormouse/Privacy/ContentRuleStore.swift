import CryptoKit
import Foundation
import WebKit

/// Installs a precompiled EasyList host list as a native `WKContentRuleList`.
/// Blocking happens in WebKit's network stack. Pages do not run a blocker script.
@MainActor
final class ContentRuleStore: ObservableObject {
    static let shared = ContentRuleStore()

    @Published private(set) var isReady = false
    @Published private(set) var lastError: String?
    @Published private(set) var ruleList: WKContentRuleList?
    /// Increments when the installed list or the on/off preference changes.
    @Published private(set) var revision: Int = 0

    private let store = WKContentRuleListStore.default()
    private var prepareTask: Task<Void, Never>?
    private var installedIdentifier: String?

    private init() {}

    /// Load the bundled list and install it once. Later launches reuse WebKit's compiled cache.
    func prepare() async {
        if let prepareTask {
            await prepareTask.value
            return
        }
        let task = Task { @MainActor in
            await self.prepareUniquely()
        }
        prepareTask = task
        await task.value
        if prepareTask == task {
            prepareTask = nil
        }
    }

    func noteBlockingChanged() {
        revision += 1
    }

    /// Attach the compiled list when blocking is on. No cosmetic user script.
    func apply(to controller: WKUserContentController) {
        guard BrowserPreferences.shared.blockAds, let ruleList else { return }
        controller.add(ruleList)
    }

    // MARK: - Internals

    private func prepareUniquely() async {
        let bundled = Self.loadBundledJSON()
        if let bundled, await install(json: bundled, note: nil) {
            return
        }
        let note = bundled == nil
            ? "Bundled blocklist missing; using the short ad-host list"
            : "Full list rejected by WebKit; using the short ad-host list"
        if await install(json: Self.embeddedFallbackJSON, note: note) {
            return
        }
        isReady = false
    }

    private func install(json: String, note: String?) async -> Bool {
        let json = json.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier = Self.identifier(for: json)
        if identifier == installedIdentifier, ruleList != nil {
            return true
        }
        if let cached = await lookup(identifier) {
            adopt(list: cached, identifier: identifier, note: note)
            return true
        }
        do {
            let list = try await compile(json: json, identifier: identifier)
            adopt(list: list, identifier: identifier, note: note)
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    private func adopt(list: WKContentRuleList, identifier: String, note: String?) {
        ruleList = list
        installedIdentifier = identifier
        lastError = note
        isReady = true
        revision += 1
    }

    private func lookup(_ identifier: String) async -> WKContentRuleList? {
        await withCheckedContinuation { continuation in
            guard let store else {
                continuation.resume(returning: nil)
                return
            }
            store.lookUpContentRuleList(forIdentifier: identifier) { list, _ in
                continuation.resume(returning: list)
            }
        }
    }

    private func compile(json: String, identifier: String) async throws -> WKContentRuleList {
        try await withCheckedThrowingContinuation { continuation in
            guard let store else {
                continuation.resume(throwing: ContentRuleError.storeUnavailable)
                return
            }
            store.compileContentRuleList(
                forIdentifier: identifier,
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

    private static func loadBundledJSON() -> String? {
        let url = Bundle.main.url(forResource: "blocker", withExtension: "json", subdirectory: "Blocker")
            ?? Bundle.main.url(forResource: "blocker", withExtension: "json")
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.first == "[", trimmed.last == "]" else { return nil }
        return trimmed
    }

    private static func identifier(for json: String) -> String {
        let digest = SHA256.hash(data: Data(json.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "app.dormouse.blocking.\(hex)"
    }

    /// Used only when the bundled list is missing or WebKit refuses it.
    static let embeddedFallbackJSON = #"""
    [{"trigger":{"url-filter":"^https?://([a-zA-Z0-9-]+\\.)*doubleclick\\.net([^a-zA-Z0-9_.%-].*)?$","load-type":["third-party"]},"action":{"type":"block"}},{"trigger":{"url-filter":"^https?://([a-zA-Z0-9-]+\\.)*googlesyndication\\.com([^a-zA-Z0-9_.%-].*)?$","load-type":["third-party"]},"action":{"type":"block"}},{"trigger":{"url-filter":"^https?://([a-zA-Z0-9-]+\\.)*googleadservices\\.com([^a-zA-Z0-9_.%-].*)?$","load-type":["third-party"]},"action":{"type":"block"}},{"trigger":{"url-filter":"^https?://([a-zA-Z0-9-]+\\.)*googletagmanager\\.com([^a-zA-Z0-9_.%-].*)?$","load-type":["third-party"]},"action":{"type":"block"}},{"trigger":{"url-filter":"^https?://([a-zA-Z0-9-]+\\.)*googletagservices\\.com([^a-zA-Z0-9_.%-].*)?$","load-type":["third-party"]},"action":{"type":"block"}},{"trigger":{"url-filter":"^https?://([a-zA-Z0-9-]+\\.)*adservice\\.google\\.com([^a-zA-Z0-9_.%-].*)?$"},"action":{"type":"block"}},{"trigger":{"url-filter":"^https?://([a-zA-Z0-9-]+\\.)*facebook\\.net([^a-zA-Z0-9_.%-].*)?$","load-type":["third-party"]},"action":{"type":"block"}},{"trigger":{"url-filter":"^https?://([a-zA-Z0-9-]+\\.)*scorecardresearch\\.com([^a-zA-Z0-9_.%-].*)?$"},"action":{"type":"block"}},{"trigger":{"url-filter":"^https?://([a-zA-Z0-9-]+\\.)*quantserve\\.com([^a-zA-Z0-9_.%-].*)?$"},"action":{"type":"block"}},{"trigger":{"url-filter":"^https?://([a-zA-Z0-9-]+\\.)*outbrain\\.com([^a-zA-Z0-9_.%-].*)?$","load-type":["third-party"]},"action":{"type":"block"}},{"trigger":{"url-filter":"^https?://([a-zA-Z0-9-]+\\.)*taboola\\.com([^a-zA-Z0-9_.%-].*)?$","load-type":["third-party"]},"action":{"type":"block"}},{"trigger":{"url-filter":"^https?://([a-zA-Z0-9-]+\\.)*adnxs\\.com([^a-zA-Z0-9_.%-].*)?$"},"action":{"type":"block"}},{"trigger":{"url-filter":"^https?://([a-zA-Z0-9-]+\\.)*adsrvr\\.org([^a-zA-Z0-9_.%-].*)?$"},"action":{"type":"block"}},{"trigger":{"url-filter":"^https?://([a-zA-Z0-9-]+\\.)*amazon-adsystem\\.com([^a-zA-Z0-9_.%-].*)?$"},"action":{"type":"block"}},{"trigger":{"url-filter":"^https?://([a-zA-Z0-9-]+\\.)*moatads\\.com([^a-zA-Z0-9_.%-].*)?$"},"action":{"type":"block"}}]
    """#
}

enum ContentRuleError: LocalizedError {
    case compilationReturnedNil
    case storeUnavailable

    var errorDescription: String? {
        switch self {
        case .compilationReturnedNil:
            "WKContentRuleListStore returned nil without an error"
        case .storeUnavailable:
            "WKContentRuleListStore.default() is unavailable"
        }
    }
}
