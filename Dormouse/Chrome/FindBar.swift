import SwiftUI
import WebKit

/// Lightweight Chrome-style find-in-page strip.
struct FindBar: View {
    @ObservedObject var tabs: TabManager
    @Binding var isPresented: Bool
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var matchFound: Bool?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Find in page", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit { find(backwards: false) }

            if let matchFound {
                Text(matchFound ? "Found" : "No matches")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(matchFound ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.orange))
                    .frame(minWidth: 72, alignment: .trailing)
                    .transition(.opacity)
            }

            HStack(spacing: 0) {
                ChromeIconButton(
                    systemName: "chevron.up",
                    help: "Previous (⇧⌘G)",
                    disabled: query.isEmpty
                ) {
                    find(backwards: true)
                }
                ChromeIconButton(
                    systemName: "chevron.down",
                    help: "Next (⌘G)",
                    disabled: query.isEmpty
                ) {
                    find(backwards: false)
                }
            }

            ChromeIconButton(systemName: "xmark", help: "Close (⎋)") {
                dismiss()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(ChromeTheme.findBarBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
        }
        .onAppear {
            focused = true
            if !query.isEmpty { find(backwards: false) }
        }
        .onChange(of: query) { _, newValue in
            if newValue.isEmpty {
                clearHighlights()
                matchFound = nil
            } else {
                find(backwards: false)
            }
        }
        .onChange(of: tabs.activeTabID) { _, _ in
            if isPresented, !query.isEmpty {
                find(backwards: false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dormouseFindNext)) { note in
            if let manager = note.object as? TabManager, manager !== tabs { return }
            if note.object == nil, FocusedBrowser.tabs !== tabs { return }
            guard isPresented else { return }
            find(backwards: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .dormouseFindPrevious)) { note in
            if let manager = note.object as? TabManager, manager !== tabs { return }
            if note.object == nil, FocusedBrowser.tabs !== tabs { return }
            guard isPresented else { return }
            find(backwards: true)
        }
        .onExitCommand {
            dismiss()
        }
        .animation(.easeOut(duration: 0.12), value: matchFound)
    }

    private func find(backwards: Bool) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            matchFound = nil
            return
        }
        tabs.findInActiveTab(trimmed, backwards: backwards) { found in
            matchFound = found
        }
    }

    private func clearHighlights() {
        tabs.findInActiveTab("", backwards: false) { _ in }
    }

    private func dismiss() {
        clearHighlights()
        isPresented = false
        DispatchQueue.main.async {
            tabs.activeWebView()?.window?.makeFirstResponder(tabs.activeWebView())
        }
    }
}
