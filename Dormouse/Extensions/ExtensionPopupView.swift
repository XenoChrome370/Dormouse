import SwiftUI
import WebKit

/// On-demand popup surface for a lazily activated extension.
struct ExtensionPopupView: View {
    @ObservedObject var manager: LazyExtensionManager
    let extensionID: String

    var body: some View {
        Group {
            if let webView = manager.activateFromToolbar(extensionID: extensionID) {
                ExtensionWKRepresentable(webView: webView)
            } else {
                Text("Unable to load extension")
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
        .frame(width: 360, height: 480)
        .onDisappear {
            manager.dismissPopup(extensionID: extensionID)
        }
    }
}

private struct ExtensionWKRepresentable: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
