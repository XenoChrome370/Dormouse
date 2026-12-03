import Foundation
import os

struct HistoryEntry: Identifiable, Codable, Equatable, Sendable {
    var url: URL
    var title: String
    var host: String
    var visitCount: Int
    var lastVisited: Date

    var id: String { url.absoluteString }
}

struct HistoryMatch: Identifiable, Equatable, Sendable {
    var url: URL
    var title: String
    var host: String
    var detail: String

    var id: String { url.absoluteString }
}

/// Local visit log. Private tabs never enter the list.
@MainActor
final class SessionHistory: ObservableObject {
    static let shared = SessionHistory()

    nonisolated static let pageCap = 10_000
    nonisolated static let suggestionCap = 6

    @Published private(set) var entries: [HistoryEntry] = []
    @Published private(set) var storageError: String?

    private static let logger = Logger(subsystem: "app.dormouse.browser", category: "history")
    private let persistenceQueue = DispatchQueue(label: "app.dormouse.history.persistence", qos: .utility)
    private let persistenceURL: URL
    private var didFinishLoading = false
    private var wasClearedBeforeLoading = false

    private init() {
        persistenceURL = Self.applicationSupportDirectory
            .appendingPathComponent("Browser", isDirectory: true)
            .appendingPathComponent("history.json")
        let destination = persistenceURL
        let logger = Self.logger
        persistenceQueue.async { [weak self] in
            var storedEntries: [HistoryEntry] = []
            var loadError: Error?
            do {
                let data = try Data(contentsOf: destination)
                storedEntries = Array(try JSONDecoder().decode([HistoryEntry].self, from: data).prefix(Self.pageCap))
            } catch {
                if (error as NSError).code != NSFileReadNoSuchFileError {
                    loadError = error
                    logger.error("Could not load history: \(error.localizedDescription, privacy: .public)")
                }
            }
            DispatchQueue.main.async {
                self?.finishLoading(storedEntries, error: loadError)
            }
        }
    }

    func record(url: URL, title: String, isPrivate: Bool) {
        guard !isPrivate else { return }
        guard let normalized = Self.normalize(url) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = normalized.host ?? ""
        let displayTitle = String((trimmed.isEmpty ? host : trimmed).prefix(300))
        var next = entries
        if let index = next.firstIndex(where: { $0.url.absoluteString == normalized.absoluteString }) {
            var entry = next.remove(at: index)
            entry.visitCount += 1
            entry.lastVisited = Date()
            if !trimmed.isEmpty {
                entry.title = displayTitle
            }
            next.insert(entry, at: 0)
        } else {
            next.insert(
                HistoryEntry(
                    url: normalized,
                    title: displayTitle,
                    host: host,
                    visitCount: 1,
                    lastVisited: Date()
                ),
                at: 0
            )
            if next.count > Self.pageCap {
                next.removeLast(next.count - Self.pageCap)
            }
        }
        entries = next
        persist()
    }

    func remove(url: URL) {
        guard let normalized = Self.normalize(url) else { return }
        let next = entries.filter { $0.url.absoluteString != normalized.absoluteString }
        guard next.count != entries.count else { return }
        entries = next
        persist()
    }

    func clear() {
        if !didFinishLoading {
            wasClearedBeforeLoading = true
        }
        entries = []
        persist()
    }

    func flush() {
        persistenceQueue.sync {}
    }

    func title(for url: URL) -> String? {
        guard let normalized = Self.normalize(url) else { return nil }
        return entries.first(where: { $0.url.absoluteString == normalized.absoluteString })?.title
    }

    nonisolated static func suggestions(
        matching query: String,
        in entries: [HistoryEntry],
        limit: Int = suggestionCap
    ) -> [HistoryMatch] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty, limit > 0 else { return [] }
        var ranked: [(entry: HistoryEntry, score: Int)] = []
        ranked.reserveCapacity(min(limit, entries.count))

        for entry in entries {
            let title = entry.title.lowercased()
            let host = entry.host.lowercased()
            let path = entry.url.path.lowercased()
            let absolute = entry.url.absoluteString.lowercased()
            var score = 0
            if host.hasPrefix(needle) {
                score += 120
            } else if host.contains(needle) {
                score += 70
            }
            if title.hasPrefix(needle) {
                score += 90
            } else if title.contains(needle) {
                score += 50
            }
            if path.contains(needle) {
                score += 30
            } else if absolute.contains(needle) {
                score += 20
            }
            guard score > 0 else { continue }
            score += min(entry.visitCount, 20)

            let insertionIndex = ranked.firstIndex { current in
                score > current.score
                    || (score == current.score && entry.lastVisited > current.entry.lastVisited)
            } ?? ranked.endIndex
            guard insertionIndex < limit else { continue }
            ranked.insert((entry, score), at: insertionIndex)
            if ranked.count > limit {
                ranked.removeLast()
            }
        }

        return ranked.map { entry, _ in
            HistoryMatch(
                url: entry.url,
                title: entry.title,
                host: entry.host,
                detail: Self.detail(for: entry.url)
            )
        }
    }

    /// http(s) only. Strips fragments, credentials, and common click-tracking parameters.
    static func normalize(_ url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let scheme = components.scheme?.lowercased() ?? ""
        guard scheme == "http" || scheme == "https" else { return nil }
        components.user = nil
        components.password = nil
        guard let host = components.host?.lowercased(), !host.isEmpty else { return nil }
        components.scheme = scheme
        components.host = host
        components.fragment = nil
        if components.path.isEmpty || components.path == "/" {
            components.path = ""
        }
        if let items = components.queryItems, !items.isEmpty {
            let kept = items.filter { !isTrackingParameter($0.name) }
            components.queryItems = kept.isEmpty ? nil : kept
        }
        guard let normalized = components.url else { return nil }
        if normalized.absoluteString.count > 2048 { return nil }
        return normalized
    }

    private static func isTrackingParameter(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasPrefix("utm_") { return true }
        switch lower {
        case "fbclid", "gclid", "gbraid", "wbraid", "dclid", "msclkid",
             "mc_cid", "mc_eid", "igshid", "yclid", "_ga", "twclid",
             "ttclid", "li_fat_id", "scid", "epik", "srsltid", "vero_id":
            return true
        default:
            return false
        }
    }

    nonisolated private static func detail(for url: URL) -> String {
        let host = url.host ?? ""
        var path = url.path
        if path == "/" { path = "" }
        if let query = url.query, !query.isEmpty {
            path += "?\(query)"
        }
        if path.isEmpty { return host }
        return host + path
    }

    private func persist() {
        let snapshot = entries
        let destination = persistenceURL
        let logger = Self.logger
        persistenceQueue.async { [weak self] in
            do {
                try FileManager.default.createDirectory(
                    at: destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: destination, options: .atomic)
                DispatchQueue.main.async {
                    self?.storageError = nil
                }
            } catch {
                logger.error("Could not save history: \(error.localizedDescription, privacy: .public)")
                DispatchQueue.main.async {
                    self?.storageError = "History could not be saved."
                }
            }
        }
    }

    private func finishLoading(_ storedEntries: [HistoryEntry], error: Error?) {
        didFinishLoading = true
        storageError = error == nil ? nil : "History could not be loaded."
        if !wasClearedBeforeLoading {
            merge(storedEntries)
        }
        if wasClearedBeforeLoading || !entries.isEmpty {
            persist()
        }
    }

    private func merge(_ storedEntries: [HistoryEntry]) {
        var merged = Array(storedEntries.prefix(Self.pageCap))
        for local in entries.reversed() {
            if let index = merged.firstIndex(where: { $0.id == local.id }) {
                var previous = merged.remove(at: index)
                previous.visitCount += local.visitCount
                previous.title = local.title
                previous.lastVisited = local.lastVisited
                merged.insert(previous, at: 0)
            } else {
                merged.insert(local, at: 0)
            }
        }
        entries = Array(merged.prefix(Self.pageCap))
    }

    private static var applicationSupportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dormouse", isDirectory: true)
    }
}
