import AppKit
import SwiftUI

struct LocationBar: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject private var preferences = BrowserPreferences.shared
    @FocusState private var focused: Bool
    @State private var draft: String = ""
    @State private var hoveringOmnibox = false
    @State private var suggestions: [HistoryMatch] = []
    @State private var highlightedSuggestion: Int?

    var body: some View {
        HStack(alignment: .top, spacing: 2) {
            navButtons
            VStack(alignment: .leading, spacing: 4) {
                omnibox
                if !suggestions.isEmpty {
                    suggestionList
                }
            }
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
                help: tabs.activeTab?.isLoading == true ? "Stop" : "Reload (⌘R)",
                disabled: tabs.activeTab?.page == .history
            ) {
                if tabs.activeTab?.isLoading == true {
                    tabs.stopLoading()
                } else {
                    tabs.reload()
                }
            }

            ChromeIconButton(
                systemName: "house",
                help: "Home"
            ) {
                tabs.goHome()
            }
        }
    }

    private var omnibox: some View {
        HStack(spacing: 8) {
            securityGlyph

            ZStack(alignment: .leading) {
                // Chrome: dim path while idle; TextField stays for editing/focus.
                if !focused, tabs.activeTab?.url != nil, !draft.isEmpty {
                    idleURLLabel
                        .allowsHitTesting(false)
                }

                TextField(placeholder, text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($focused)
                    .foregroundStyle(focused || tabs.activeTab?.url == nil ? Color.primary : Color.clear)
                    .onSubmit {
                        if let index = highlightedSuggestion, suggestions.indices.contains(index) {
                            choose(suggestions[index])
                        } else {
                            tabs.navigateActive(to: draft)
                            focused = false
                            suggestions = []
                            highlightedSuggestion = nil
                            DispatchQueue.main.async {
                                tabs.activeWebView()?.window?.makeFirstResponder(tabs.activeWebView())
                            }
                        }
                    }
                    .onKeyPress(keys: [.downArrow, .upArrow]) { press in
                        moveHighlight(press.key == .downArrow ? 1 : -1)
                    }
            }

            if let id = tabs.activeTabID, let zoom = tabs.zoomFactors[id], abs(zoom - 1) > 0.01 {
                Button {
                    tabs.resetZoom()
                } label: {
                    Text("\(Int((zoom * 100).rounded()))%")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("Actual size (⌘0)")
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
            } else if hoveringOmnibox || focused, tabs.activeTab?.url != nil {
                Button {
                    tabs.copyActiveURL()
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Copy URL (⌘⇧C)")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ChromeTheme.omniboxFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(omniboxBorder, lineWidth: focused ? 1.5 : 1)
                )
        )
        .onHover { hoveringOmnibox = $0 }
        .onChange(of: tabs.activeTabID) { _, _ in
            syncFromActiveTab()
            refreshSuggestions()
        }
        .onChange(of: tabs.activeTab?.url) { _, _ in
            if !focused { syncFromActiveTab() }
        }
        .onChange(of: tabs.activeTab?.isPrivate) { _, _ in
            refreshSuggestions()
        }
        .onChange(of: draft) { _, _ in
            highlightedSuggestion = nil
            refreshSuggestions()
        }
        .onChange(of: focused) { _, isFocused in
            if isFocused {
                // Chrome omnibox: expand to full URL and select-all for quick replace.
                draft = LocationResolver.editingString(for: tabs.activeTab?.url)
                selectAllInFieldEditor()
            } else {
                syncFromActiveTab()
                suggestions = []
                highlightedSuggestion = nil
            }
        }
        .onAppear { syncFromActiveTab() }
        .onExitCommand {
            if focused {
                focused = false
                syncFromActiveTab()
                DispatchQueue.main.async {
                    tabs.activeWebView()?.window?.makeFirstResponder(tabs.activeWebView())
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dormouseFocusLocationBar)) { note in
            // Only the focused window's omnibox should react.
            if let manager = note.object as? TabManager, manager !== tabs { return }
            if note.object == nil, FocusedBrowser.tabs !== tabs { return }
            focused = true
            draft = LocationResolver.editingString(for: tabs.activeTab?.url)
            selectAllInFieldEditor()
        }
    }

    private var idleURLLabel: some View {
        let parts = LocationResolver.displayParts(for: tabs.activeTab?.url)
        return HStack(spacing: 0) {
            Text(parts.host)
                .foregroundStyle(.primary)
            Text(parts.path)
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .truncationMode(.tail)
    }

    private var omniboxBorder: Color {
        if focused { return ChromeTheme.omniboxFocusedStroke }
        if tabs.activeTab?.isPrivate == true { return ChromeTheme.privateAccent.opacity(0.45) }
        return Color.primary.opacity(0.06)
    }

    private var placeholder: String {
        if draft.hasPrefix("!") {
            return "Bang search — e.g. !g cats"
        }
        return "Search \(preferences.searchEngine.title) or type a URL"
    }

    @ViewBuilder
    private var securityGlyph: some View {
        let url = tabs.activeTab?.url
        if focused && draft.hasPrefix("!") {
            Image(systemName: "sparkle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .help("Bang shortcut")
        } else if url == nil {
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

    private var suggestionList: some View {
        VStack(spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, match in
                Button {
                    choose(match)
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(match.title)
                            .font(.system(size: 13))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(match.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(index == highlightedSuggestion ? Color.accentColor.opacity(0.16) : Color.clear)
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { highlightedSuggestion = index }
                }
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func refreshSuggestions() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let next: [HistoryMatch]
        if focused, !trimmed.isEmpty, tabs.activeTab?.isPrivate != true {
            next = SessionHistory.shared.suggestions(matching: trimmed)
        } else {
            next = []
        }
        if next != suggestions {
            suggestions = next
        }
        if let index = highlightedSuggestion, !next.indices.contains(index) {
            highlightedSuggestion = nil
        }
    }

    private func moveHighlight(_ delta: Int) -> KeyPress.Result {
        guard !suggestions.isEmpty else { return .ignored }
        if delta > 0 {
            if let current = highlightedSuggestion {
                highlightedSuggestion = min(suggestions.count - 1, current + 1)
            } else {
                highlightedSuggestion = 0
            }
        } else if let current = highlightedSuggestion {
            highlightedSuggestion = current == 0 ? nil : current - 1
        } else {
            // Nothing is highlighted yet. Let the caret move instead of swallowing Up.
            return .ignored
        }
        return .handled
    }

    private func choose(_ match: HistoryMatch) {
        let target = match.url.absoluteString
        suggestions = []
        highlightedSuggestion = nil
        focused = false
        draft = LocationResolver.displayString(for: match.url)
        tabs.navigateActive(to: target)
        DispatchQueue.main.async {
            tabs.activeWebView()?.window?.makeFirstResponder(tabs.activeWebView())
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
    @State private var visible = false

    var body: some View {
        GeometryReader { geo in
            let progress = state.model.progress
            let loading = state.model.isLoading
            ZStack(alignment: .leading) {
                Color.clear
                if visible {
                    Rectangle()
                        .fill(ChromeTheme.progress)
                        .frame(width: max(2, geo.size.width * max(progress, loading ? 0.02 : progress)))
                        .opacity(loading || progress < 1 ? 1 : 0)
                }
            }
        }
        .frame(height: 2)
        .animation(.linear(duration: 0.08), value: state.model.progress)
        .animation(.easeOut(duration: 0.25), value: visible)
        .onChange(of: state.model.isLoading) { _, loading in
            if loading {
                visible = true
            } else if state.model.progress >= 1 {
                // Hold the completed bar briefly, then fade away.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                    if !state.model.isLoading {
                        withAnimation(.easeOut(duration: 0.25)) {
                            visible = false
                        }
                    }
                }
            } else {
                visible = false
            }
        }
        .onChange(of: state.model.progress) { _, progress in
            if state.model.isLoading || (progress > 0 && progress < 1) {
                visible = true
            }
        }
        .onAppear {
            visible = state.model.isLoading || (state.model.progress > 0 && state.model.progress < 1)
        }
    }
}

extension Notification.Name {
    static let dormouseFocusLocationBar = Notification.Name("dormouse.focusLocationBar")
    static let dormouseToggleFindBar = Notification.Name("dormouse.toggleFindBar")
    static let dormouseFindNext = Notification.Name("dormouse.findNext")
    static let dormouseFindPrevious = Notification.Name("dormouse.findPrevious")
    static let dormouseShowHistory = Notification.Name("dormouse.showHistory")
    static let dormouseShortcutsChanged = Notification.Name("dormouse.shortcutsChanged")
}
