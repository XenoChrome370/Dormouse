import SwiftUI
import WebKit

/// NSViewRepresentable wrapper around a live `WKWebView` owned by `TabManager`.
struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    var onInteract: (() -> Void)? = nil

    func makeNSView(context: Context) -> NSView {
        // Container absorbs Auto Layout; WKWebView is autoresized inside to avoid
        // SwiftUI ↔ AppKit constraint fights that abort the process.
        let container = WKContainerView()
        container.onInteract = onInteract
        container.embed(webView)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let container = nsView as? WKContainerView else { return }
        container.onInteract = onInteract
        if container.webView !== webView {
            container.embed(webView)
        }
    }
}

private final class WKContainerView: NSView {
    private(set) weak var webView: WKWebView?
    var onInteract: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        // The hosting window is already layer-backed, so this view gets a layer
        // too. Never means that layer is not given its own backing store.
        // WKWebView owns the only surface this container needs.
        layerContentsRedrawPolicy = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func embed(_ webView: WKWebView) {
        // A background tab was hidden so it would drop its compositor surface.
        webView.isHidden = false
        if self.webView === webView, webView.superview === self { return }
        self.webView?.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = true
        webView.autoresizingMask = [.width, .height]
        webView.frame = bounds
        addSubview(webView)
        self.webView = webView
    }

    private var clickMonitor: Any?

    override func layout() {
        super.layout()
        webView?.frame = bounds
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
        guard window != nil else { return }
        // hitTest often runs before NSApp.currentEvent is the mouse-down, so a
        // click on the page never focused the pane. A local monitor sees the
        // event NSApp is about to deliver, including clicks sent to this window.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            let local = self.convert(event.locationInWindow, from: nil)
            guard self.bounds.contains(local) else { return event }
            let interact = self.onInteract
            DispatchQueue.main.async { interact?() }
            return event
        }
    }

    deinit {
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
        }
    }
}
