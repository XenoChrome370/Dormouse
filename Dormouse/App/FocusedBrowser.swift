import AppKit
import SwiftUI

/// Points shell commands / key monitors at the key window's `TabManager`.
@MainActor
enum FocusedBrowser {
    private(set) static weak var tabs: TabManager?
    private(set) static weak var extensions: LazyExtensionManager?

    static func activate(_ manager: TabManager) {
        tabs = manager
    }

    static func clear(_ manager: TabManager) {
        if tabs === manager {
            tabs = nil
        }
    }

    static func bindExtensions(_ manager: LazyExtensionManager) {
        extensions = manager
    }
}

/// Binds a window-local `TabManager` when its hosting window becomes key.
struct WindowFocusBinder: NSViewRepresentable {
    let tabs: TabManager

    func makeNSView(context: Context) -> FocusProbeView {
        let view = FocusProbeView()
        view.tabs = tabs
        return view
    }

    func updateNSView(_ nsView: FocusProbeView, context: Context) {
        nsView.tabs = tabs
    }

    final class FocusProbeView: NSView {
        weak var tabs: TabManager?
        private var becomeKeyObserver: NSObjectProtocol?
        private var resignObserver: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tearDownObservers()
            guard let window else { return }

            if window.isKeyWindow, let tabs {
                FocusedBrowser.activate(tabs)
            }

            becomeKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let tabs = self?.tabs else { return }
                    FocusedBrowser.activate(tabs)
                }
            }

            resignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let tabs = self?.tabs else { return }
                    FocusedBrowser.clear(tabs)
                }
            }
        }

        deinit {
            tearDownObservers()
        }

        private func tearDownObservers() {
            if let becomeKeyObserver {
                NotificationCenter.default.removeObserver(becomeKeyObserver)
                self.becomeKeyObserver = nil
            }
            if let resignObserver {
                NotificationCenter.default.removeObserver(resignObserver)
                self.resignObserver = nil
            }
        }
    }
}
