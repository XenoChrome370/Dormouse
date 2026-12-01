import Foundation
import WebKit

/// Native side of `chrome.*` — storage, messaging, and a thin tabs/action API.
@MainActor
final class ExtensionBridge: NSObject, WKScriptMessageHandlerWithReply {
    weak var manager: LazyExtensionManager?
    private let storage = ExtensionStorage()

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        guard message.name == ChromeAPIPolyfill.messageHandlerName else {
            replyHandler(nil, "unknown handler")
            return
        }
        guard let body = message.body as? [String: Any],
              let extensionID = body["extensionId"] as? String,
              let method = body["method"] as? String
        else {
            replyHandler(nil, "invalid message")
            return
        }
        let args = body["args"] as? [String: Any] ?? [:]
        let context = body["context"] as? String

        Task { @MainActor in
            do {
                let result = try await handle(
                    extensionID: extensionID,
                    method: method,
                    args: args,
                    context: context,
                    sourceWebView: message.webView
                )
                replyHandler(["result": result as Any], nil)
            } catch {
                replyHandler(nil, error.localizedDescription)
            }
        }
    }

    func purgeStorage(extensionID: String) {
        storage.purge(extensionID: extensionID)
    }

    // MARK: - Dispatch

    private func handle(
        extensionID: String,
        method: String,
        args: [String: Any],
        context: String?,
        sourceWebView: WKWebView?
    ) async throws -> Any {
        guard let manager, manager.isInstalled(extensionID: extensionID) else {
            throw BridgeError.unknownExtension
        }

        switch method {
        case "storage.get":
            return storage.get(extensionID: extensionID, keys: args["keys"])
        case "storage.set":
            let items = args["items"] as? [String: Any] ?? [:]
            storage.set(extensionID: extensionID, items: items)
            return NSNull()
        case "storage.remove":
            storage.remove(extensionID: extensionID, keys: args["keys"])
            return NSNull()
        case "storage.clear":
            storage.clear(extensionID: extensionID)
            return NSNull()

        case "runtime.sendMessage":
            let targetID = (args["targetId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? extensionID
            let message = args["message"] ?? NSNull()
            return await manager.deliverRuntimeMessage(
                from: extensionID,
                to: targetID,
                message: message,
                excluding: sourceWebView
            )

        case "tabs.query":
            return manager.queryTabs(queryInfo: args["queryInfo"] as? [String: Any] ?? [:])
        case "tabs.get":
            guard let tabId = Self.uuid(from: args["tabId"]) else { throw BridgeError.invalidArguments }
            guard let tab = manager.tabSnapshot(id: tabId) else { throw BridgeError.tabNotFound }
            return tab
        case "tabs.create":
            let props = args["createProperties"] as? [String: Any] ?? [:]
            return manager.createTab(properties: props)
        case "tabs.update":
            guard let tabId = Self.uuid(from: args["tabId"]) else { throw BridgeError.invalidArguments }
            let props = args["updateProperties"] as? [String: Any] ?? [:]
            return try manager.updateTab(id: tabId, properties: props)
        case "tabs.sendMessage":
            guard let tabId = Self.uuid(from: args["tabId"]) else { throw BridgeError.invalidArguments }
            let message = args["message"] ?? NSNull()
            return await manager.deliverTabMessage(
                extensionID: extensionID,
                tabID: tabId,
                message: message
            )

        case "action.setBadgeText":
            let text = args["text"] as? String
            manager.setBadgeText(extensionID: extensionID, text: text)
            return NSNull()
        case "action.setTitle":
            if let title = args["title"] as? String {
                manager.setActionTitle(extensionID: extensionID, title: title)
            }
            return NSNull()
        case "action.openPopup":
            manager.requestOpenPopup(extensionID: extensionID)
            return NSNull()

        default:
            throw BridgeError.unsupported(method)
        }
    }

    private static func uuid(from value: Any?) -> UUID? {
        if let id = value as? String { return UUID(uuidString: id) }
        return nil
    }

    enum BridgeError: LocalizedError {
        case unknownExtension
        case invalidArguments
        case tabNotFound
        case unsupported(String)

        var errorDescription: String? {
            switch self {
            case .unknownExtension: return "Unknown extension"
            case .invalidArguments: return "Invalid arguments"
            case .tabNotFound: return "Tab not found"
            case .unsupported(let method): return "Unsupported API: \(method)"
            }
        }
    }
}

/// Serves `dormouse-extension://{id}/…` resources from an installed package.
final class ExtensionURLSchemeHandler: NSObject, WKURLSchemeHandler {
    weak var manager: LazyExtensionManager?

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              url.scheme?.lowercased() == "dormouse-extension",
              let extensionID = url.host,
              let manager,
              let fileURL = manager.resourceURL(extensionID: extensionID, path: url.path)
        else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let mime = mimeType(for: fileURL.pathExtension)
            let response = URLResponse(
                url: url,
                mimeType: mime,
                expectedContentLength: data.count,
                textEncodingName: "utf-8"
            )
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        } catch {
            urlSchemeTask.didFailWithError(error)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "js": return "text/javascript"
        case "css": return "text/css"
        case "html", "htm": return "text/html"
        case "json": return "application/json"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        default: return "application/octet-stream"
        }
    }
}
