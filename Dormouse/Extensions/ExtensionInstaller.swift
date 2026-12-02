import Foundation
import UniformTypeIdentifiers

/// Install Chrome-style unpacked folders, ZIP archives, and CRX packages into
/// `~/Library/Application Support/Dormouse/Extensions`.
enum ExtensionInstaller {
    enum InstallError: LocalizedError {
        case missingManifest
        case invalidArchive
        case copyFailed(String)
        case unsupportedPackage

        var errorDescription: String? {
            switch self {
            case .missingManifest:
                return "No valid manifest.json found in the package."
            case .invalidArchive:
                return "Could not read the extension archive."
            case .copyFailed(let message):
                return message
            case .unsupportedPackage:
                return "Unsupported package. Choose an unpacked folder, .zip, or .crx."
            }
        }
    }

    static var userExtensionsDirectory: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!
            .appendingPathComponent("Dormouse/Extensions", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Install from a user-picked file/folder URL. Returns the installed directory.
    @discardableResult
    static func install(from sourceURL: URL) throws -> URL {
        var isDir: ObjCBool = false
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else {
            throw InstallError.unsupportedPackage
        }

        let staging = fm.temporaryDirectory
            .appendingPathComponent("dormouse-ext-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)

        let packageRoot: URL
        if isDir.boolValue {
            try copyDirectory(from: sourceURL, to: staging.appendingPathComponent("pkg"))
            packageRoot = staging.appendingPathComponent("pkg")
        } else {
            let ext = sourceURL.pathExtension.lowercased()
            let archiveURL = staging.appendingPathComponent("package.zip")
            switch ext {
            case "zip":
                try fm.copyItem(at: sourceURL, to: archiveURL)
            case "crx":
                try extractCRX(from: sourceURL, to: archiveURL)
            default:
                throw InstallError.unsupportedPackage
            }
            let unzipped = staging.appendingPathComponent("unzipped", isDirectory: true)
            try fm.createDirectory(at: unzipped, withIntermediateDirectories: true)
            try unzip(archiveURL, into: unzipped)
            packageRoot = try findExtensionRoot(in: unzipped)
        }

        let manifestURL = packageRoot.appendingPathComponent("manifest.json")
        guard fm.fileExists(atPath: manifestURL.path) else {
            throw InstallError.missingManifest
        }
        guard
            let data = try? Data(contentsOf: manifestURL),
            let manifest = try? JSONDecoder().decode(ExtensionManifest.self, from: data)
        else {
            throw InstallError.missingManifest
        }

        let folderName = sanitizedID(name: manifest.name, version: manifest.version)
        let destination = userExtensionsDirectory.appendingPathComponent(folderName, isDirectory: true)
        // Copy beside the live folder, then swap. Deleting the destination first
        // drops the installed extension when the copy fails halfway.
        let swapName = ".\(folderName).\(UUID().uuidString)"
        let swapSource = userExtensionsDirectory.appendingPathComponent(swapName, isDirectory: true)
        do {
            try copyDirectory(from: packageRoot, to: swapSource)
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: swapSource)
            } else {
                try fm.moveItem(at: swapSource, to: destination)
            }
        } catch {
            try? fm.removeItem(at: swapSource)
            throw InstallError.copyFailed(error.localizedDescription)
        }
        return destination
    }

    static func uninstall(directoryURL: URL) throws {
        let userRoot = userExtensionsDirectory.standardizedFileURL
        let target = directoryURL.standardizedFileURL
        guard target.path.hasPrefix(userRoot.path + "/") else {
            throw InstallError.copyFailed("Bundled extensions cannot be removed from Settings.")
        }
        try FileManager.default.removeItem(at: target)
    }

    // MARK: - Helpers

    private static func sanitizedID(name: String, version: String) -> String {
        let base = name
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let ver = version
            .replacingOccurrences(of: "[^a-zA-Z0-9._-]+", with: "-", options: .regularExpression)
        let stem = base.isEmpty ? "extension" : base
        return "\(stem)-\(ver)"
    }

    private static func copyDirectory(from: URL, to: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: to.path) {
            try fm.removeItem(at: to)
        }
        try fm.copyItem(at: from, to: to)
    }

    private static func findExtensionRoot(in directory: URL) throws -> URL {
        let manifest = directory.appendingPathComponent("manifest.json")
        if FileManager.default.fileExists(atPath: manifest.path) {
            return directory
        }
        let contents = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        for item in contents {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue {
                let nested = item.appendingPathComponent("manifest.json")
                if FileManager.default.fileExists(atPath: nested.path) {
                    return item
                }
            }
        }
        throw InstallError.missingManifest
    }

    private static func unzip(_ zipURL: URL, into destination: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-qq", zipURL.path, "-d", destination.path]
        let err = Pipe()
        process.standardError = err
        process.standardOutput = Pipe()
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw InstallError.invalidArchive
        }
    }

    /// CRX2/CRX3 → raw ZIP bytes.
    private static func extractCRX(from crxURL: URL, to zipURL: URL) throws {
        let data = try Data(contentsOf: crxURL)
        guard data.count > 16 else { throw InstallError.invalidArchive }
        let magic = String(data: data.prefix(4), encoding: .ascii)
        guard magic == "Cr24" else {
            // Some "crx" downloads are already zip.
            if data.prefix(2) == Data([0x50, 0x4b]) {
                try data.write(to: zipURL)
                return
            }
            throw InstallError.invalidArchive
        }
        let version: UInt32 = data.subdata(in: 4..<8).withUnsafeBytes { $0.load(as: UInt32.self) }
        let zipData: Data
        if version == 2 {
            let pubKeyLen = Int(data.subdata(in: 8..<12).withUnsafeBytes { $0.load(as: UInt32.self) })
            let sigLen = Int(data.subdata(in: 12..<16).withUnsafeBytes { $0.load(as: UInt32.self) })
            let offset = 16 + pubKeyLen + sigLen
            guard offset < data.count else { throw InstallError.invalidArchive }
            zipData = data.suffix(from: offset)
        } else if version == 3 {
            let headerSize = Int(data.subdata(in: 8..<12).withUnsafeBytes { $0.load(as: UInt32.self) })
            let offset = 12 + headerSize
            guard offset < data.count else { throw InstallError.invalidArchive }
            zipData = data.suffix(from: offset)
        } else {
            throw InstallError.invalidArchive
        }
        try zipData.write(to: zipURL)
    }
}

extension UTType {
    static var crxPackage: UTType {
        UTType(filenameExtension: "crx") ?? .data
    }
}
