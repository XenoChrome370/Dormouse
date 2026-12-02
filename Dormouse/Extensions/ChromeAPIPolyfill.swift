import Foundation

/// JS shim that approximates the Chrome extension API surface inside WKWebView.
///
/// Uses `webkit.messageHandlers.dormouseExtension` (with reply) for native I/O.
/// Listeners for `runtime.onMessage` are kept in-page; Swift delivers via
/// `globalThis.__dormouseDeliverMessage`.
enum ChromeAPIPolyfill {
    static let messageHandlerName = "dormouseExtension"

    /// Build the polyfill for a given extension id / context.
    static func source(extensionID: String, context: Context) -> String {
        // One shared body; only the id / context literals change per call.
        template
            .replacingOccurrences(of: "__EXT_ID__", with: jsonString(extensionID))
            .replacingOccurrences(of: "__CONTEXT__", with: jsonString(context.rawValue))
    }

    private static let template = """
        (function () {
          const EXT_ID = __EXT_ID__;
          const CONTEXT = __CONTEXT__;
          if (globalThis.__dormouseChromeReady === EXT_ID) return;
          globalThis.__dormouseChromeReady = EXT_ID;

          const pendingListeners = [];
          const onMessage = {
            addListener(fn) {
              if (typeof fn === "function") pendingListeners.push(fn);
            },
            removeListener(fn) {
              const i = pendingListeners.indexOf(fn);
              if (i >= 0) pendingListeners.splice(i, 1);
            },
            hasListener(fn) {
              return pendingListeners.indexOf(fn) >= 0;
            }
          };

          globalThis.__dormouseDeliverMessage = function (message, sender) {
            let handled = false;
            for (const fn of pendingListeners.slice()) {
              try {
                const result = fn(message, sender || { id: EXT_ID }, function () {});
                if (result === true) handled = true;
              } catch (err) {
                console.error("[dormouse chrome.runtime.onMessage]", err);
              }
            }
            return handled;
          };

          function post(method, args) {
            const payload = {
              extensionId: EXT_ID,
              context: CONTEXT,
              method: method,
              args: args || {}
            };
            const handler = window.webkit
              && window.webkit.messageHandlers
              && window.webkit.messageHandlers.dormouseExtension;
            if (!handler || typeof handler.postMessage !== "function") {
              return Promise.reject(new Error("Dormouse extension bridge unavailable"));
            }
            return new Promise(function (resolve, reject) {
              try {
                const result = handler.postMessage(payload);
                if (result && typeof result.then === "function") {
                  result.then(function (reply) {
                    if (reply && reply.error) reject(new Error(reply.error));
                    else resolve(reply && Object.prototype.hasOwnProperty.call(reply, "result")
                      ? reply.result
                      : reply);
                  }, reject);
                } else {
                  resolve(result);
                }
              } catch (err) {
                reject(err);
              }
            });
          }

          function withCallback(promise, callback) {
            if (typeof callback === "function") {
              promise.then(function (value) {
                try { callback(value); } catch (err) { console.error(err); }
              }, function (err) {
                console.error(err);
                try { callback(undefined); } catch (_) {}
              });
              return undefined;
            }
            return promise;
          }

          const runtime = {
            id: EXT_ID,
            getManifest() {
              return null;
            },
            getURL(path) {
              const clean = String(path || "").replace(/^\\/+/, "");
              return "dormouse-extension://" + EXT_ID + "/" + clean;
            },
            sendMessage(extensionIdOrMessage, messageOrCallback, maybeCallback) {
              let targetId = EXT_ID;
              let message = extensionIdOrMessage;
              let callback = messageOrCallback;
              if (typeof extensionIdOrMessage === "string" && arguments.length >= 2
                  && typeof messageOrCallback !== "function") {
                targetId = extensionIdOrMessage;
                message = messageOrCallback;
                callback = maybeCallback;
              } else if (typeof messageOrCallback === "function") {
                callback = messageOrCallback;
              }
              return withCallback(
                post("runtime.sendMessage", { targetId: targetId, message: message }),
                callback
              );
            },
            onMessage: onMessage,
            lastError: null
          };

          const storageArea = {
            get(keys, callback) {
              return withCallback(post("storage.get", { keys: keys == null ? null : keys }), callback);
            },
            set(items, callback) {
              return withCallback(post("storage.set", { items: items || {} }), callback);
            },
            remove(keys, callback) {
              return withCallback(post("storage.remove", { keys: keys }), callback);
            },
            clear(callback) {
              return withCallback(post("storage.clear", {}), callback);
            }
          };

          const tabsApi = {
            query(queryInfo, callback) {
              return withCallback(post("tabs.query", { queryInfo: queryInfo || {} }), callback);
            },
            get(tabId, callback) {
              return withCallback(post("tabs.get", { tabId: tabId }), callback);
            },
            create(createProperties, callback) {
              return withCallback(post("tabs.create", { createProperties: createProperties || {} }), callback);
            },
            update(tabId, updateProperties, callback) {
              return withCallback(
                post("tabs.update", { tabId: tabId, updateProperties: updateProperties || {} }),
                callback
              );
            },
            sendMessage(tabId, message, callback) {
              return withCallback(
                post("tabs.sendMessage", { tabId: tabId, message: message }),
                callback
              );
            }
          };

          const actionApi = {
            setBadgeText(details, callback) {
              return withCallback(post("action.setBadgeText", details || {}), callback);
            },
            setTitle(details, callback) {
              return withCallback(post("action.setTitle", details || {}), callback);
            },
            openPopup(callback) {
              return withCallback(post("action.openPopup", {}), callback);
            }
          };

          const chrome = globalThis.chrome || {};
          chrome.runtime = Object.assign(chrome.runtime || {}, runtime);
          chrome.storage = Object.assign(chrome.storage || {}, {
            local: storageArea,
            sync: storageArea,
            session: storageArea
          });
          chrome.tabs = Object.assign(chrome.tabs || {}, tabsApi);
          chrome.action = Object.assign(chrome.action || {}, actionApi);
          chrome.browserAction = chrome.action;
          chrome.extension = Object.assign(chrome.extension || {}, {
            getURL: runtime.getURL,
            getBackgroundPage: function () { return null; }
          });
          chrome.i18n = Object.assign(chrome.i18n || {}, {
            getMessage: function (name, substitutions) {
              if (!name) return "";
              if (substitutions == null) return String(name);
              return String(name) + ":" + String(substitutions);
            },
            getUILanguage: function () {
              return (navigator.language || "en").replace("_", "-");
            }
          });
          chrome.__dormouse = true;
          globalThis.chrome = chrome;
          globalThis.browser = chrome;
        })();
        """

    enum Context: String {
        case popup
        case contentScript = "content_script"
        case background
    }

    private static func jsonString(_ value: String) -> String {
        // A bare string is a JSON fragment. Without `.fragmentsAllowed`,
        // JSONSerialization raises NSInvalidArgumentException — `try?` does not
        // catch it, and opening a popup SIGTRAPs inside AppKit layout.
        guard let data = try? JSONSerialization.data(
            withJSONObject: value,
            options: [.fragmentsAllowed]
        ), let text = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return text
    }
}
