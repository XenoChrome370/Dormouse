import Foundation

/// Per-extension `chrome.storage.local` backed by JSON on disk.
@MainActor
final class ExtensionStorage {
    private var cache: [String: [String: Any]] = [:]
    private let rootURL: URL

    init(rootURL: URL? = nil) {
        if let rootURL {
            self.rootURL = rootURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first!
                .appendingPathComponent("Dormouse/ExtensionStorage", isDirectory: true)
            self.rootURL = support
        }
        try? FileManager.default.createDirectory(at: self.rootURL, withIntermediateDirectories: true)
    }

    func get(extensionID: String, keys: Any?) -> [String: Any] {
        let store = load(extensionID)
        guard let keys else { return store }
        if let key = keys as? String {
            if let value = store[key] {
                return [key: value]
            }
            return [:]
        }
        if let list = keys as? [String] {
            var out: [String: Any] = [:]
            for key in list {
                if let value = store[key] {
                    out[key] = value
                }
            }
            return out
        }
        if let defaults = keys as? [String: Any] {
            var out: [String: Any] = [:]
            out.reserveCapacity(defaults.count)
            for (key, defaultValue) in defaults {
                out[key] = store[key] ?? defaultValue
            }
            return out
        }
        return store
    }

    func set(extensionID: String, items: [String: Any]) {
        var store = load(extensionID)
        for (key, value) in items {
            store[key] = value
        }
        save(extensionID, store)
    }

    func remove(extensionID: String, keys: Any?) {
        var store = load(extensionID)
        if let key = keys as? String {
            store.removeValue(forKey: key)
        } else if let list = keys as? [String] {
            for key in list {
                store.removeValue(forKey: key)
            }
        }
        save(extensionID, store)
    }

    func clear(extensionID: String) {
        cache[extensionID] = [:]
        let url = fileURL(for: extensionID)
        try? FileManager.default.removeItem(at: url)
    }

    func purge(extensionID: String) {
        cache.removeValue(forKey: extensionID)
        try? FileManager.default.removeItem(at: fileURL(for: extensionID))
    }

    private func load(_ extensionID: String) -> [String: Any] {
        if let cached = cache[extensionID] {
            return cached
        }
        let url = fileURL(for: extensionID)
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any]
        else {
            cache[extensionID] = [:]
            return [:]
        }
        cache[extensionID] = dict
        return dict
    }

    private func save(_ extensionID: String, _ store: [String: Any]) {
        cache[extensionID] = store
        let url = fileURL(for: extensionID)
        guard JSONSerialization.isValidJSONObject(store),
              let data = try? JSONSerialization.data(withJSONObject: store, options: [.prettyPrinted])
        else {
            return
        }
        try? data.write(to: url, options: [.atomic])
    }

    private func fileURL(for extensionID: String) -> URL {
        let safe = extensionID
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return rootURL.appendingPathComponent("\(safe).json")
    }
}
