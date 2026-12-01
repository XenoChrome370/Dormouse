import Foundation

/// MV3-compatible extension manifest (metadata only — never executes background workers).
struct ExtensionManifest: Codable, Hashable, Sendable {
    var manifestVersion: Int
    var name: String
    var version: String
    var description: String?
    var action: Action?
    var commands: [String: Command]?
    var contentScripts: [ContentScript]?
    var permissions: [String]?
    var hostPermissions: [String]?
    var icons: [String: String]?

    enum CodingKeys: String, CodingKey {
        case manifestVersion = "manifest_version"
        case name, version, description, action, commands
        case contentScripts = "content_scripts"
        case permissions
        case hostPermissions = "host_permissions"
        case icons
    }

    struct Action: Codable, Hashable, Sendable {
        var defaultTitle: String?
        var defaultPopup: String?
        var defaultIcon: [String: String]?

        enum CodingKeys: String, CodingKey {
            case defaultTitle = "default_title"
            case defaultPopup = "default_popup"
            case defaultIcon = "default_icon"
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
        var js: [String]?
        var css: [String]?
        var runAt: String?
        var allFrames: Bool?

        enum CodingKeys: String, CodingKey {
            case matches, js, css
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
    let commands: [ExtensionCommand]
    let contentScripts: [ExtensionManifest.ContentScript]
    /// When false (default), content scripts require an explicit user tap / host opt-in.
    var hostActivationEnabled: Bool

    struct ExtensionCommand: Hashable, Sendable {
        let name: String
        let shortcut: String?
        let description: String?
    }

    init(id: String, directoryURL: URL, manifest: ExtensionManifest, hostActivationEnabled: Bool = false) {
        self.id = id
        self.directoryURL = directoryURL
        self.manifest = manifest
        self.title = manifest.action?.defaultTitle ?? manifest.name
        self.permissions = manifest.permissions ?? []
        self.hostPermissions = manifest.hostPermissions ?? []
        self.popupRelativePath = manifest.action?.defaultPopup
        self.contentScripts = manifest.contentScripts ?? []
        self.hostActivationEnabled = hostActivationEnabled

        let iconName = manifest.icons?["48"]
            ?? manifest.icons?["32"]
            ?? manifest.icons?["16"]
            ?? manifest.action?.defaultIcon?["48"]
        self.iconPath = iconName.map { directoryURL.appendingPathComponent($0) }

        self.commands = (manifest.commands ?? [:]).map { key, value in
            let shortcut = value.suggestedKey?.mac ?? value.suggestedKey?.defaultKey
            return ExtensionCommand(name: key, shortcut: shortcut, description: value.description)
        }
    }
}
