import Foundation

/// Chrome MV2/MV3-compatible extension manifest (parsed subset).
struct ExtensionManifest: Codable, Hashable, Sendable {
    var manifestVersion: Int
    var name: String
    var version: String
    var description: String?
    var action: Action?
    var browserAction: Action?
    var pageAction: Action?
    var background: Background?
    var optionsUI: OptionsUI?
    var optionsPage: String?
    var commands: [String: Command]?
    var contentScripts: [ContentScript]?
    var permissions: [String]?
    var hostPermissions: [String]?
    var optionalPermissions: [String]?
    var icons: [String: String]?

    enum CodingKeys: String, CodingKey {
        case manifestVersion = "manifest_version"
        case name, version, description, action, commands, icons, background
        case browserAction = "browser_action"
        case pageAction = "page_action"
        case optionsUI = "options_ui"
        case optionsPage = "options_page"
        case contentScripts = "content_scripts"
        case permissions
        case hostPermissions = "host_permissions"
        case optionalPermissions = "optional_permissions"
    }

    /// Effective toolbar action (MV3 `action`, else MV2 browser/page action).
    var resolvedAction: Action? {
        action ?? browserAction ?? pageAction
    }

    var resolvedOptionsPage: String? {
        optionsUI?.page ?? optionsPage
    }

    struct Action: Codable, Hashable, Sendable {
        var defaultTitle: String?
        var defaultPopup: String?
        var defaultIcon: IconValue?

        enum CodingKeys: String, CodingKey {
            case defaultTitle = "default_title"
            case defaultPopup = "default_popup"
            case defaultIcon = "default_icon"
        }
    }

    /// Icons may be a path string or a size→path map.
    enum IconValue: Codable, Hashable, Sendable {
        case path(String)
        case map([String: String])

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let path = try? container.decode(String.self) {
                self = .path(path)
                return
            }
            self = .map(try container.decode([String: String].self))
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .path(let path): try container.encode(path)
            case .map(let map): try container.encode(map)
            }
        }

        var preferredPath: String? {
            switch self {
            case .path(let path): return path
            case .map(let map):
                return map["48"] ?? map["32"] ?? map["16"] ?? map.values.sorted(by: >).first
            }
        }

        var asMap: [String: String] {
            switch self {
            case .path(let path): return ["48": path]
            case .map(let map): return map
            }
        }
    }

    struct Background: Codable, Hashable, Sendable {
        var serviceWorker: String?
        var scripts: [String]?
        var persistent: Bool?
        var type: String?

        enum CodingKeys: String, CodingKey {
            case serviceWorker = "service_worker"
            case scripts, persistent, type
        }
    }

    struct OptionsUI: Codable, Hashable, Sendable {
        var page: String?
        var openInTab: Bool?

        enum CodingKeys: String, CodingKey {
            case page
            case openInTab = "open_in_tab"
        }
    }

    struct Command: Codable, Hashable, Sendable {
        var suggestedKey: SuggestedKey?
        var description: String?

        enum CodingKeys: String, CodingKey {
            case suggestedKey = "suggested_key"
            case description
        }

        struct SuggestedKey: Codable, Hashable, Sendable {
            var defaultKey: String?
            var mac: String?

            enum CodingKeys: String, CodingKey {
                case defaultKey = "default"
                case mac
            }
        }
    }

    struct ContentScript: Codable, Hashable, Sendable {
        var matches: [String]
        var excludeMatches: [String]?
        var js: [String]?
        var css: [String]?
        var runAt: String?
        var allFrames: Bool?

        enum CodingKeys: String, CodingKey {
            case matches, js, css
            case excludeMatches = "exclude_matches"
            case runAt = "run_at"
            case allFrames = "all_frames"
        }
    }

}

/// Lightweight registration record kept in memory at startup.
struct ExtensionMetadata: Identifiable, Hashable, Sendable {
    let id: String
    let directoryURL: URL
    let manifest: ExtensionManifest
    let title: String
    let iconPath: URL?
    let permissions: [String]
    let hostPermissions: [String]
    let popupRelativePath: String?
    let optionsRelativePath: String?
    let commands: [ExtensionCommand]
    let contentScripts: [ExtensionManifest.ContentScript]
    let isBundled: Bool
    /// When false (default), content scripts require an explicit user tap / host opt-in.
    var hostActivationEnabled: Bool
    /// Master enable switch — disabled extensions stay registered but do nothing.
    var isEnabled: Bool
    /// Live badge text from `chrome.action.setBadgeText`.
    var badgeText: String?

    struct ExtensionCommand: Hashable, Sendable {
        let name: String
        let shortcut: String?
        let description: String?
    }

    init(
        id: String,
        directoryURL: URL,
        manifest: ExtensionManifest,
        isBundled: Bool = false,
        hostActivationEnabled: Bool = false,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.directoryURL = directoryURL
        self.manifest = manifest
        self.isBundled = isBundled
        let action = manifest.resolvedAction
        self.title = action?.defaultTitle ?? manifest.name
        self.permissions = manifest.permissions ?? []
        self.hostPermissions = manifest.hostPermissions ?? []
        self.popupRelativePath = action?.defaultPopup
        self.optionsRelativePath = manifest.resolvedOptionsPage
        self.contentScripts = manifest.contentScripts ?? []
        self.hostActivationEnabled = hostActivationEnabled
        self.isEnabled = isEnabled
        self.badgeText = nil

        let iconName = manifest.icons?["128"]
            ?? manifest.icons?["48"]
            ?? manifest.icons?["32"]
            ?? manifest.icons?["16"]
            ?? action?.defaultIcon?.preferredPath
        self.iconPath = iconName.map { directoryURL.appendingPathComponent($0) }

        self.commands = (manifest.commands ?? [:]).map { key, value in
            let shortcut = value.suggestedKey?.mac ?? value.suggestedKey?.defaultKey
            return ExtensionCommand(name: key, shortcut: shortcut, description: value.description)
        }
    }
}
