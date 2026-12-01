import SwiftUI
import WebKit

/// NSViewRepresentable wrapper around a live `WKWebView` owned by `TabManager`.
struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView {
        webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
