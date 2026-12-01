import SwiftUI
import WebKit

/// On-demand popup surface for a lazily activated extension.
struct ExtensionPopupView: View {
    @ObservedObject var manager: LazyExtensionManager
    let extensionID: String
    @State private var webView: WKWebView?

    var body: some View {
        Group {
            if let webView {
                ExtensionWKRepresentable(webView: webView)
                    .id(extensionID)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 360, height: 480)
        .onAppear {
            webView = manager.activateFromToolbar(extensionID: extensionID)
        }
        .onChange(of: extensionID) { _, newID in
            webView = manager.activateFromToolbar(extensionID: newID)
        }
        .onDisappear {
            manager.dismissPopup(extensionID: extensionID)
            webView = nil
        }
    }
}

private struct ExtensionWKRepresentable: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = ExtensionContainerView()
        container.embed(webView)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let container = nsView as? ExtensionContainerView else { return }
        if container.webView !== webView {
            container.embed(webView)
        }
    }
}

private final class ExtensionContainerView: NSView {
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
        webView.removeFromSuperview()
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
