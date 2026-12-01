import SwiftUI
import WebKit

/// NSViewRepresentable wrapper around a live `WKWebView` owned by `TabManager`.
struct WebViewHost: NSViewRepresentable, Equatable {
    let webView: WKWebView

    static func == (lhs: WebViewHost, rhs: WebViewHost) -> Bool {
        lhs.webView === rhs.webView
    }

    func makeNSView(context: Context) -> NSView {
        // Container absorbs Auto Layout; WKWebView is autoresized inside to avoid
        // SwiftUI ↔ AppKit constraint fights that abort the process.
        let container = WKContainerView()
        container.embed(webView)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let container = nsView as? WKContainerView else { return }
        if container.webView !== webView {
            container.embed(webView)
        }
    }
}

private final class WKContainerView: NSView {
    private(set) weak var webView: WKWebView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func embed(_ webView: WKWebView) {
        if self.webView === webView, webView.superview === self { return }
        self.webView?.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = true
        webView.autoresizingMask = [.width, .height]
        webView.frame = bounds
        addSubview(webView)
        self.webView = webView
    }

    override func layout() {
        super.layout()
        webView?.frame = bounds
    }
}
