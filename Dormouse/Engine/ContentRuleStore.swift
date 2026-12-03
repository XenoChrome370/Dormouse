import CryptoKit
import Foundation
import WebKit

/// Reads the bundled blocklist off the main thread. A matching size and mtime
/// means WebKit already compiled this file, so the JSON stays on disk.
private enum RuleListFile {
    struct Stamp: Codable, Sendable {
        var byteCount: Int
        var modifiedMillis: Int64
        var identifier: String
    }

    enum Source: Sendable {
        case cached(String)
        case json(String, Stamp)
        case missing
    }

    /// Bumped when untyped host blocks are scoped off media. Old stamps name
    /// a list that still matches every video segment.
    private static let defaultsKey = "dormouse.contentRuleStamp.2"

    static func bundledSource() -> Source {
        guard let url = bundledURL() else { return .missing }
        if let saved = loadStamp(),
           let meta = fileMeta(url),
           meta.byteCount == saved.byteCount,
           meta.modifiedMillis == saved.modifiedMillis
        {
            return .cached(saved.identifier)
        }
        guard let read = read(url) else { return .missing }
        return .json(read.json, read.stamp)
    }

    static func readBundled() -> (json: String, stamp: Stamp)? {
        guard let url = bundledURL() else { return nil }
        return read(url)
    }

    static func saveStamp(_ stamp: Stamp) {
        guard stamp.modifiedMillis >= 0, let data = try? JSONEncoder().encode(stamp) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }

    static func identifier(for json: String) -> String {
        let digest = SHA256.hash(data: Data(json.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "app.dormouse.blocking.\(hex)"
    }

    private static func bundledURL() -> URL? {
        Bundle.main.url(forResource: "blocker", withExtension: "json", subdirectory: "Blocker")
            ?? Bundle.main.url(forResource: "blocker", withExtension: "json")
    }

    private static func loadStamp() -> Stamp? {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey) else { return nil }
        return try? JSONDecoder().decode(Stamp.self, from: data)
    }

    private static func fileMeta(_ url: URL) -> (byteCount: Int, modifiedMillis: Int64)? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize,
              let date = values.contentModificationDate
        else { return nil }
        return (size, Int64((date.timeIntervalSince1970 * 1000).rounded()))
    }

    private static func read(_ url: URL) -> (json: String, stamp: Stamp)? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.first == "[", trimmed.last == "]" else { return nil }
        let scoped = scopeHostBlocks(trimmed)
        let meta = fileMeta(url)
        let stamp = Stamp(
            byteCount: meta?.byteCount ?? trimmed.utf8.count,
            modifiedMillis: meta?.modifiedMillis ?? -1,
            identifier: identifier(for: scoped)
        )
        return (scoped, stamp)
    }

    /// Host blocks with no resource type match every request. Media segments
    /// on a video page are that hot path, so those blocks match every type
    /// except media. Rules that already name a type, and every exception, stay as written.
    ///
    /// Each rule is copied once. An untyped block gets the resource-type list
    /// inserted in place. The bundled list is about 45,000 objects; building
    /// that graph in one shot is the launch spike this avoids.
    static func scopeHostBlocks(_ json: String) -> String {
        guard json.first == "[" else { return json }
        var output = String()
        output.reserveCapacity(json.utf8.count + 45_000 * resourceTypeInsertion.utf8.count)
        output.append("[")
        var cursor = json.index(after: json.startIndex)
        var wroteRule = false
        while cursor < json.endIndex {
            while cursor < json.endIndex, json[cursor] == " " || json[cursor] == "\n"
                    || json[cursor] == "\r" || json[cursor] == "\t" || json[cursor] == "," {
                cursor = json.index(after: cursor)
            }
            if cursor < json.endIndex, json[cursor] == "]" { break }
            guard cursor < json.endIndex, json[cursor] == "{",
                  let end = endOfJSONValue(json, from: cursor)
            else { return json }
            if wroteRule { output.append(",") }
            wroteRule = true
            let rule = json[cursor..<end]
            if let scoped = scopeBlockRule(rule) {
                output.append(scoped)
            } else {
                output.append(contentsOf: rule)
            }
            cursor = end
        }
        output.append("]")
        return output
    }

    /// End index just past one JSON object or array, respecting strings.
    private static func endOfJSONValue(_ text: String, from start: String.Index) -> String.Index? {
        guard start < text.endIndex else { return nil }
        let open = text[start]
        let close: Character
        if open == "{" { close = "}" }
        else if open == "[" { close = "]" }
        else { return nil }
        var depth = 0
        var inString = false
        var escape = false
        var index = start
        while index < text.endIndex {
            let character = text[index]
            if inString {
                if escape {
                    escape = false
                } else if character == "\\" {
                    escape = true
                } else if character == "\"" {
                    inString = false
                }
            } else if character == "\"" {
                inString = true
            } else if character == open {
                depth += 1
            } else if character == close {
                depth -= 1
                if depth == 0 {
                    return text.index(after: index)
                }
            }
            index = text.index(after: index)
        }
        return nil
    }

    /// Inserts the resource-type list into an untyped block, just before the
    /// trigger object closes. Typed rules and exceptions come back unchanged (`nil`).
    private static func scopeBlockRule(_ rule: Substring) -> String? {
        guard !rule.contains("\"resource-type\""),
              let action = rule.range(of: blockActionSuffix),
              action.lowerBound > rule.startIndex
        else { return nil }
        let brace = rule.index(before: action.lowerBound)
        guard rule[brace] == "}" else { return nil }
        var result = String()
        result.reserveCapacity(rule.utf16.count + resourceTypeInsertion.utf16.count)
        result.append(contentsOf: rule[..<brace])
        result.append(resourceTypeInsertion)
        result.append(contentsOf: rule[brace...])
        return result
    }

    private static let resourceTypeInsertion =
        ",\"resource-type\":[\"document\",\"image\",\"style-sheet\",\"script\",\"font\",\"raw\",\"svg-document\",\"popup\"]"
    /// Closes the trigger object and starts a block action. The shipped list
    /// always writes `trigger` before `action`.
    private static let blockActionSuffix = ",\"action\":{\"type\":\"block\"}"
}

/// Installs a precompiled EasyList and EasyPrivacy host list as a native
/// `WKContentRuleList`. Blocking happens in WebKit's network stack, so pages
/// fetch fewer ad and tracker resources and do not run a blocker script.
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
        if ruleList != nil {
            isReady = true
            return
        }
        if !BrowserPreferences.shared.blockAds {
            isReady = true
            return
        }
        if let prepareTask {
            await prepareTask.value
            if ruleList != nil || !BrowserPreferences.shared.blockAds {
                if ruleList != nil { isReady = true }
                return
            }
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
        guard BrowserPreferences.shared.blockAds, ruleList == nil else { return }
        isReady = false
        Task { await prepare() }
    }

    /// Attach the compiled list when blocking is on. No cosmetic user script.
    func apply(to controller: WKUserContentController) {
        guard BrowserPreferences.shared.blockAds, let ruleList else { return }
        controller.add(ruleList)
    }

    // MARK: - Internals

    private func prepareUniquely() async {
        guard BrowserPreferences.shared.blockAds else {
            isReady = true
            return
        }

        let source = await Task.detached(priority: .userInitiated) {
            RuleListFile.bundledSource()
        }.value

        guard BrowserPreferences.shared.blockAds else {
            isReady = true
            return
        }

        var hadBundled = false
        switch source {
        case .cached(let identifier):
            hadBundled = true
            if await installCached(identifier: identifier) {
                return
            }
            let reread = await Task.detached(priority: .userInitiated) {
                RuleListFile.readBundled()
            }.value
            if let reread, await install(json: reread.json, stamp: reread.stamp, note: nil) {
                return
            }
        case .json(let json, let stamp):
            hadBundled = true
            if await install(json: json, stamp: stamp, note: nil) {
                return
            }
        case .missing:
            break
        }

        let note = hadBundled
            ? "Full list rejected by WebKit; using the short ad-host list"
            : "Bundled blocklist missing; using the short ad-host list"
        if await install(json: RuleListFile.scopeHostBlocks(Self.embeddedFallbackJSON), stamp: nil, note: note) {
            return
        }
        isReady = false
    }

    private func installCached(identifier: String) async -> Bool {
        if identifier == installedIdentifier, ruleList != nil {
            isReady = true
            return true
        }
        guard let cached = await lookup(identifier) else { return false }
        adopt(list: cached, identifier: identifier, note: nil)
        return true
    }

    private func install(json: String, stamp: RuleListFile.Stamp?, note: String?) async -> Bool {
        let json = json.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier = stamp?.identifier ?? Self.identifier(for: json)
        if identifier == installedIdentifier, ruleList != nil {
            return true
        }
        if let cached = await lookup(identifier) {
            adopt(list: cached, identifier: identifier, note: note)
            if let stamp { RuleListFile.saveStamp(stamp) }
            return true
        }
        do {
            let list = try await compile(json: json, identifier: identifier)
            adopt(list: list, identifier: identifier, note: note)
            if let stamp { RuleListFile.saveStamp(stamp) }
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

    private nonisolated static func identifier(for json: String) -> String {
        RuleListFile.identifier(for: json)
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
