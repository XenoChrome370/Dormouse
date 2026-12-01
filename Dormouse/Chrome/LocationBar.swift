import AppKit
import SwiftUI

struct LocationBar: View {
    @ObservedObject var tabs: TabManager
    @FocusState private var focused: Bool
    @State private var draft: String = ""

    var body: some View {
        HStack(spacing: 4) {
            navButtons
            omnibox
        }
    }

    private var navButtons: some View {
        HStack(spacing: 0) {
            ChromeIconButton(
                systemName: "chevron.left",
                help: "Back (⌘[)",
                disabled: !(tabs.activeTab?.canGoBack ?? false)
            ) {
                tabs.goBack()
            }

            ChromeIconButton(
                systemName: "chevron.right",
                help: "Forward (⌘])",
                disabled: !(tabs.activeTab?.canGoForward ?? false)
            ) {
                tabs.goForward()
            }

            ChromeIconButton(
                systemName: tabs.activeTab?.isLoading == true ? "xmark" : "arrow.clockwise",
                help: tabs.activeTab?.isLoading == true ? "Stop" : "Reload"
            ) {
                if tabs.activeTab?.isLoading == true {
                    tabs.stopLoading()
                } else {
                    tabs.reload()
                }
            }
        }
    }

    private var omnibox: some View {
        HStack(spacing: 8) {
            securityGlyph

            TextField("Search or type a URL", text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit {
                    tabs.navigateActive(to: draft)
                    focused = false
                    DispatchQueue.main.async {
                        tabs.activeWebView()?.window?.makeFirstResponder(tabs.activeWebView())
                    }
                }

            if focused && !draft.isEmpty {
                Button {
                    draft = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(ChromeTheme.omniboxFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(
                            focused ? ChromeTheme.omniboxFocusedStroke : Color.clear,
                            lineWidth: 1.5
                        )
                )
        )
        .onChange(of: tabs.activeTabID) { _, _ in
            syncFromActiveTab()
        }
        .onChange(of: tabs.activeTab?.url) { _, _ in
            if !focused { syncFromActiveTab() }
        }
        .onChange(of: focused) { _, isFocused in
            if isFocused {
                // Chrome omnibox: expand to full URL and select-all for quick replace.
                draft = LocationResolver.editingString(for: tabs.activeTab?.url)
                selectAllInFieldEditor()
            } else {
                syncFromActiveTab()
            }
        }
        .onAppear { syncFromActiveTab() }
        .onReceive(NotificationCenter.default.publisher(for: .dormouseFocusLocationBar)) { note in
            // Only the focused window's omnibox should react.
            if let manager = note.object as? TabManager, manager !== tabs { return }
            if note.object == nil, FocusedBrowser.tabs !== tabs { return }
            focused = true
            draft = LocationResolver.editingString(for: tabs.activeTab?.url)
            selectAllInFieldEditor()
        }
    }

    @ViewBuilder
    private var securityGlyph: some View {
        let url = tabs.activeTab?.url
        if url == nil {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
        } else if url?.scheme?.lowercased() == "https" {
            Image(systemName: "lock.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .help("Connection is secure")
        } else if url?.scheme?.lowercased() == "http" {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .help("Not secure")
        } else {
            Image(systemName: "globe")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private func syncFromActiveTab() {
        draft = LocationResolver.displayString(for: tabs.activeTab?.url)
    }

    private func selectAllInFieldEditor() {
        DispatchQueue.main.async {
            guard focused else { return }
            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
        }
    }
}

/// Thin Chrome-style navigation progress under the toolbar.
/// Observes only the active tab's load state, so progress ticks don't redraw the web view.
struct NavigationProgressBar: View {
    @ObservedObject var tabs: TabManager

    var body: some View {
        if let id = tabs.activeTabID, let state = tabs.loadState(for: id) {
            ProgressTrack(state: state)
        } else {
            Color.clear.frame(height: 2)
        }
    }
}

private struct ProgressTrack: View {
    @ObservedObject var state: TabLoadState

    var body: some View {
        GeometryReader { geo in
            let progress = state.model.progress
            let loading = state.model.isLoading
            ZStack(alignment: .leading) {
                Color.clear
                if loading || (progress > 0 && progress < 1) {
                    Rectangle()
                        .fill(ChromeTheme.progress)
                        .frame(width: max(2, geo.size.width * progress))
                }
            }
        }
        .frame(height: 2)
        .animation(.linear(duration: 0.08), value: state.model.progress)
    }
}

extension Notification.Name {
    static let dormouseFocusLocationBar = Notification.Name("dormouse.focusLocationBar")
}
