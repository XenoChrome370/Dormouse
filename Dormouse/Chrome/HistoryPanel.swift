import SwiftUI

/// Session history drawn as its own tab. No extra WKWebView.
struct HistoryPanel: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject private var history = SessionHistory.shared
    @ObservedObject private var preferences = BrowserPreferences.shared
    var tabID: UUID

    @State private var query = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if filtered.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(filtered) { entry in
                            row(entry)
                            Divider()
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            guard tabs.activeTabID == tabID else { return }
            searchFocused = true
        }
        .onChange(of: searchFocused) { _, isFocused in
            if isFocused { tabs.focusPane(tabID) }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("History")
                        .font(.title2.weight(.semibold))
                    Text("Kept until you quit. Private tabs are not listed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Clear", role: .destructive) {
                    history.clear()
                }
                .disabled(history.entries.isEmpty)
            }
            TextField("Search history", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
        }
        .padding(16)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "clock")
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(.secondary)
            Text(query.isEmpty ? "No history yet" : "No matches")
                .font(.headline)
            Text(query.isEmpty
                 ? "Pages you open this launch show up here."
                 : "Try a different title or site.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ entry: HistoryEntry) -> some View {
        let pinned = preferences.isPinned(entry.url)
        return HStack(spacing: 8) {
            Button {
                open(entry)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    Text(entry.host)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(entry.url.absoluteString)

            Button {
                if pinned {
                    preferences.unpin(url: entry.url)
                } else {
                    preferences.pin(url: entry.url, title: entry.title)
                }
            } label: {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.borderless)
            .disabled(!pinned && preferences.pinnedShortcuts.count >= SessionHistory.tileCap)
            .help(pinned ? "Unpin" : "Pin to New Tab")

            Button(role: .destructive) {
                history.remove(url: entry.url)
            } label: {
                Image(systemName: "trash")
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.borderless)
            .help("Remove from this session")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var filtered: [HistoryEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return history.entries }
        return history.entries.filter { entry in
            entry.title.lowercased().contains(needle)
                || entry.host.lowercased().contains(needle)
                || entry.url.absoluteString.lowercased().contains(needle)
        }
    }

    private func open(_ entry: HistoryEntry) {
        tabs.focusPane(tabID)
        tabs.newTab(url: entry.url, focusOmnibox: false)
    }
}
