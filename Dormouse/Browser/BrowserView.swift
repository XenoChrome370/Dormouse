import AppKit
import SwiftUI

struct BrowserView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var session = WindowSessionBridge()

    var body: some View {
        let tabs = session.ensure(appState: appState)
        BrowserChrome(
            tabs: tabs,
            extensions: appState.extensions,
            contentRules: appState.contentRules
        )
        .background(WindowFocusBinder(tabs: tabs))
        .onAppear { FocusedBrowser.activate(tabs) }
        .onOpenURL { url in
            FocusedBrowser.activate(tabs)
            tabs.newTab(url: url)
        }
    }
}

private struct BrowserChrome: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject var extensions: LazyExtensionManager
    @ObservedObject var contentRules: ContentRuleStore
    @State private var showFindBar = false
    @State private var showHistory = false
    @State private var chromeInsets = WindowChromeInsets()

    private var isPrivateChrome: Bool {
        tabs.activeTab?.isPrivate == true
    }

    var body: some View {
        Group {
            if tabs.useVerticalTabs {
                HStack(spacing: 0) {
                    TabBar(
                        tabs: tabs,
                        extensions: extensions,
                        rulesReady: contentRules.isReady,
                        rulesHelp: contentRules.lastError ?? "Compiling content rules…",
                        leadingInset: 0,
                        topInset: chromeInsets.top
                    )
                    pageColumn
                }
            } else {
                VStack(spacing: 0) {
                    TabBar(
                        tabs: tabs,
                        extensions: extensions,
                        rulesReady: true,
                        leadingInset: chromeInsets.leading,
                        topInset: 0
                    )
                    pageColumn
                }
            }
        }
        .background(chromeBackground.animation(.easeOut(duration: 0.18), value: isPrivateChrome))
        .background(WindowChromeController(insets: $chromeInsets, title: windowTitle))
        .ignoresSafeArea(edges: .top)
        .onReceive(NotificationCenter.default.publisher(for: .dormouseToggleFindBar)) { note in
            if let manager = note.object as? TabManager, manager !== tabs { return }
            if note.object == nil, FocusedBrowser.tabs !== tabs { return }
            showFindBar.toggle()
            if !showFindBar {
                tabs.clearFindHighlight()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dormouseShowHistory)) { note in
            if let manager = note.object as? TabManager, manager !== tabs { return }
            if note.object == nil, FocusedBrowser.tabs !== tabs { return }
            showHistory.toggle()
            if showHistory {
                tabs.activeWebView()?.window?.makeFirstResponder(nil)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dormouseShortcutsChanged)) { _ in
            tabs.refreshVisibleStartPageShortcuts()
        }
    }

    private var windowTitle: String {
        let raw = tabs.activeTab?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let base = (raw.isEmpty || raw == "New Tab") ? "Dormouse" : raw
        return isPrivateChrome ? "\(base) — Private" : base
    }

    private var pageColumn: some View {
        VStack(spacing: 0) {
            toolbar
            NavigationProgressBar(tabs: tabs)
            ZStack {
                SplitViewContainer(tabs: tabs)
                if showHistory {
                    HistoryPanel(tabs: tabs) {
                        showHistory = false
                    }
                    .transition(.opacity)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if showFindBar {
                FindBar(tabs: tabs, isPresented: $showFindBar)
                    .padding(8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottomLeading) {
            StatusBubble(model: tabs.status)
        }
        .animation(.easeOut(duration: 0.16), value: showFindBar)
        .animation(.easeOut(duration: 0.16), value: showHistory)
    }

    /// Chrome layout: nav + omnibox left/center, extensions/window actions on the right.
    private var toolbar: some View {
        HStack(spacing: 6) {
            LocationBar(tabs: tabs)
            if !tabs.useVerticalTabs {
                if !contentRules.isReady {
                    ProgressView()
                        .controlSize(.small)
                        .help(contentRules.lastError ?? "Compiling content rules…")
                }
                ToolbarTrailingActions(tabs: tabs, extensions: extensions)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(chromeBackground)
    }

    private var chromeBackground: Color {
        if isPrivateChrome {
            return ChromeTheme.privateChromeBackground
        }
        return Color(nsColor: .windowBackgroundColor)
    }
}

struct WindowChromeInsets: Equatable {
    var leading: CGFloat = 8
    var top: CGFloat = 0
}

/// Pulls the page up into the title bar, reports how far the traffic lights
/// overlap that area, and keeps the window title in sync with the active tab.
struct WindowChromeController: NSViewRepresentable {
    @Binding var insets: WindowChromeInsets
    let title: String

    func makeNSView(context: Context) -> ChromeProbe {
        ChromeProbe()
    }

    func updateNSView(_ view: ChromeProbe, context: Context) {
        view.title = title
        view.onInsets = { next in
            if next != insets { insets = next }
        }
        view.pushTitle()
    }

    final class ChromeProbe: NSView {
        var title = ""
        var onInsets: ((WindowChromeInsets) -> Void)?
        private var lastInsets: WindowChromeInsets?
        private var didConfigure = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, !didConfigure else {
                pushTitle()
                report()
                return
            }
            didConfigure = true
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.styleMask.insert(.fullSizeContentView)
            window.backgroundColor = .windowBackgroundColor
            pushTitle()
            report()
        }

        override func layout() {
            super.layout()
            report()
        }

        func pushTitle() {
            guard let window, window.title != title else { return }
            window.title = title
        }

        private func report() {
            guard let window, let close = window.standardWindowButton(.closeButton) else { return }
            let fullscreen = window.styleMask.contains(.fullScreen)
            let button = close.convert(close.bounds, to: nil)
            let buttonMaxX: CGFloat
            if let zoom = window.standardWindowButton(.zoomButton) {
                buttonMaxX = zoom.convert(zoom.bounds, to: nil).maxX
            } else {
                buttonMaxX = button.maxX
            }
            let viewTop = convert(bounds, to: nil).maxY
            let overlaps = !fullscreen && viewTop > button.minY + 1
            let next = WindowChromeInsets(
                leading: overlaps ? buttonMaxX - convert(bounds, to: nil).minX + 10 : 8,
                top: overlaps ? max(0, viewTop - button.minY + 6) : 0
            )
            guard next != lastInsets else { return }
            lastInsets = next
            onInsets?(next)
        }
    }
}

/// Link target under the pointer. Drawn over the page so the web view isn't resized.
struct StatusBubble: View {
    @ObservedObject var model: StatusModel

    var body: some View {
        if !model.text.isEmpty {
            Text(model.text)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.primary.opacity(0.82))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor).opacity(0.96))
                        .shadow(color: Color.black.opacity(0.14), radius: 3, y: 1)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
                .frame(maxWidth: 520, alignment: .leading)
                .padding(8)
                .allowsHitTesting(false)
        }
    }
}
