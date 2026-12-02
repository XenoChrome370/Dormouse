import CryptoKit
import Foundation
import WebKit

/// Compiles EasyList / EasyPrivacy / uBlock filters via the Rust core and
/// installs them as native `WKContentRuleList` objects — blocking happens in
/// WebKit's C++ network stack, not via persistent JS interception.
@MainActor
final class ContentRuleStore: ObservableObject {
    static let shared = ContentRuleStore()

    static let listIdentifier = "app.dormouse.blocking"
    /// Sample rules must not replace the full list in WebKit's store. A later
    /// launch would otherwise treat that sample list as the compiled full rules.
    static let sampleListIdentifier = "app.dormouse.blocking.sample"

    /// Bump when the compiler output changes so a stale WebKit cache is rebuilt.
    private static let cacheVersion = "dormouse-rules-v2"

    @Published private(set) var isReady = false
    @Published private(set) var lastError: String?
    @Published private(set) var ruleList: WKContentRuleList?
    /// Increments each time a new list is installed. Tab hosts observe this.
    @Published private(set) var revision: Int = 0

    /// Built once per compile. Adding the same script object to each tab avoids
    /// re-escaping a large stylesheet every time a web view is created.
    private(set) var cosmeticScript: WKUserScript?

    private let store = WKContentRuleListStore.default()
    private var installedDigest: String?
    private var prepareTask: Task<Void, Never>?

    private init() {}

    /// Load bundled filter lists, compile through Rust, and install into WebKit.
    ///
    /// A matching on-disk hash reuses WebKit's compiled rule list and skips Rust
    /// entirely. Pass `force` to rebuild after the lists change.
    func prepare(force: Bool = false) async {
        if let prepareTask, !force {
            await prepareTask.value
            return
        }
        let task = Task { @MainActor in
            await self.prepareUniquely(force: force)
        }
        prepareTask = task
        await task.value
        if prepareTask == task {
            prepareTask = nil
        }
    }

    private func prepareUniquely(force: Bool) async {
        do {
            let filterData = try Self.loadBundledFilterData()
            let digest = Self.fingerprint(filterData)
            let usingSampleOnly = Self.bundledFilterCount() == 0

            if !force, digest == installedDigest, isReady {
                return
            }

            if !force, let cachedCSS = await Self.readCachedCSS(digest: digest),
               let cachedList = await lookupRuleList()
            {
                adopt(
                    list: cachedList,
                    css: cachedCSS,
                    digest: digest,
                    error: usingSampleOnly ? "Using bundled sample filters (EasyList not packaged)" : nil
                )
                return
            }

            guard let filterText = String(data: filterData, encoding: .utf8) else {
                throw ContentRuleError.invalidFilterEncoding
            }

            let compiled = try await Task.detached(priority: .userInitiated) {
                try RustBridge.compileFilters(filterText)
            }.value

            if let compiledList = try? await compileRuleList(json: compiled.json, identifier: Self.listIdentifier) {
                await Self.writeCache(digest: digest, css: compiled.css)
                adopt(
                    list: compiledList,
                    css: compiled.css,
                    digest: digest,
                    error: usingSampleOnly ? "Using bundled sample filters (EasyList not packaged)" : nil
                )
            } else {
                let sample = Self.embeddedSampleFilters
                let fallback = try await Task.detached(priority: .userInitiated) {
                    try RustBridge.compileFilters(sample)
                }.value
                let compiledList = try await compileRuleList(
                    json: fallback.json,
                    identifier: Self.sampleListIdentifier
                )
                await Self.deleteRuleCache()
                await removeRuleList(identifier: Self.listIdentifier)
                adopt(
                    list: compiledList,
                    css: fallback.css,
                    digest: nil,
                    error: "Full list rejected by WebKit; using embedded sample rules"
                )
            }
        } catch {
            self.lastError = error.localizedDescription
            self.isReady = false
        }
    }

    /// Attach the compiled rule list + cosmetic document-start CSS to a controller.
    func apply(to controller: WKUserContentController) {
        if let ruleList {
            controller.add(ruleList)
        }
        if let cosmeticScript {
            controller.addUserScript(cosmeticScript)
        }
    }

    // MARK: - Internals

    private func adopt(list: WKContentRuleList, css: String, digest: String?, error: String?) {
        ruleList = list
        // Keep only the compiled user script — drop the raw CSS string so a large
        // filter compile does not pin a second copy in the Swift heap.
        cosmeticScript = css.contains("{") ? Self.makeCosmeticScript(css) : nil
        installedDigest = digest
        lastError = error
        isReady = true
        revision += 1
    }

    private func lookupRuleList() async -> WKContentRuleList? {
        await withCheckedContinuation { continuation in
            guard let store else {
                continuation.resume(returning: nil)
                return
            }
            store.lookUpContentRuleList(forIdentifier: Self.listIdentifier) { list, _ in
                continuation.resume(returning: list)
            }
        }
    }

    private func compileRuleList(json: String, identifier: String) async throws -> WKContentRuleList {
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

    private static func bundledFilterCount() -> Int {
        let names = ["easylist", "easyprivacy", "ublock-filters"]
        return names.reduce(0) { count, name in
            let url = Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: "Filters")
                ?? Bundle.main.url(forResource: name, withExtension: "txt")
            return count + (url == nil ? 0 : 1)
        }
    }

    private static func loadBundledFilterData() throws -> Data {
        let names = ["easylist", "easyprivacy", "ublock-filters"]
        var data = Data()
        var found = 0

        for name in names {
            if let url = Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: "Filters")
                ?? Bundle.main.url(forResource: name, withExtension: "txt")
            {
                data.append(try Data(contentsOf: url))
                data.append(0x0A)
                found += 1
            }
        }

        if found == 0 {
            if let sample = Bundle.main.url(forResource: "sample-filters", withExtension: "txt", subdirectory: "Filters")
                ?? Bundle.main.url(forResource: "sample-filters", withExtension: "txt")
            {
                return try Data(contentsOf: sample)
            }
            return Data(embeddedSampleFilters.utf8)
        }

        return data
    }

    private static func fingerprint(_ data: Data) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(cacheVersion.utf8))
        hasher.update(data: data)
        let digest = hasher.finalize()
        var hex = String()
        hex.reserveCapacity(SHA256.Digest.byteCount * 2)
        let digits: [Character] = Array("0123456789abcdef")
        for byte in digest {
            hex.append(digits[Int(byte >> 4)])
            hex.append(digits[Int(byte & 0x0f)])
        }
        return hex
    }

    private static func cacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dormouse", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private static func readCachedCSS(digest: String) async -> String? {
        let dir = cacheDirectory()
        return await Task.detached(priority: .userInitiated) {
            let hashURL = dir.appendingPathComponent("rules.sha256")
            let cssURL = dir.appendingPathComponent("cosmetic.css")
            guard let stored = try? String(contentsOf: hashURL, encoding: .utf8),
                  stored == digest,
                  let css = try? String(contentsOf: cssURL, encoding: .utf8)
            else {
                return nil
            }
            return css
        }.value
    }

    private func removeRuleList(identifier: String) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            guard let store else {
                continuation.resume()
                return
            }
            store.removeContentRuleList(forIdentifier: identifier) { _ in
                continuation.resume()
            }
        }
    }

    /// Drop the on-disk hash so the next launch cannot pair full-list CSS with
    /// whatever WebKit last stored for the main identifier.
    private static func deleteRuleCache() async {
        let dir = cacheDirectory()
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            try? fm.removeItem(at: dir.appendingPathComponent("rules.sha256"))
            try? fm.removeItem(at: dir.appendingPathComponent("cosmetic.css"))
        }.value
    }

    private static func writeCache(digest: String, css: String) async {
        let dir = cacheDirectory()
        await Task.detached(priority: .utility) {
            let hashURL = dir.appendingPathComponent("rules.sha256")
            let cssURL = dir.appendingPathComponent("cosmetic.css")
            try? digest.write(to: hashURL, atomically: true, encoding: .utf8)
            try? css.write(to: cssURL, atomically: true, encoding: .utf8)
        }.value
    }

    /// Inject cosmetics before first paint without relying on extension content scripts.
    private static func makeCosmeticScript(_ css: String) -> WKUserScript {
        let escaped = css
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "$", with: "\\$")
        let source = """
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
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false)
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
    case invalidFilterEncoding
    case storeUnavailable

    var errorDescription: String? {
        switch self {
        case .compilationReturnedNil:
            "WKContentRuleListStore returned nil without an error"
        case .invalidFilterEncoding:
            "Filter lists are not valid UTF-8"
        case .storeUnavailable:
            "WKContentRuleListStore.default() is unavailable"
        }
    }
}
