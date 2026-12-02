import SwiftUI

/// Session history drawn as its own tab. No extra WKWebView.
struct HistoryPanel: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject private var history = SessionHistory.shared
    @ObservedObject private var preferences = BrowserPreferences.shared
    var tabID: UUID

    @State private var query = ""
    @State private var hoveredID: String?
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if sections.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(sections) { section in
                            Section {
                                ForEach(section.entries) { entry in
                                    row(entry)
                                }
                            } header: {
                                sectionHeader(section.title)
                            }
                        }
                    }
                    .padding(.bottom, 12)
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
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("History")
                        .font(.system(size: 22, weight: .semibold))
                    Text("Kept until you quit. Private tabs are not listed.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Clear", role: .destructive) {
                    history.clear()
                }
                .disabled(history.entries.isEmpty)
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Search history", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($searchFocused)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .background(Color(nsColor: .windowBackgroundColor))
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
        let hovered = hoveredID == entry.id
        return HStack(spacing: 10) {
            ChromeMonogram(host: entry.host, size: 22)
            Button {
                open(entry)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(entry.host)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(entry.url.absoluteString)

            if hovered || pinned {
                Button {
                    if pinned {
                        preferences.unpin(url: entry.url)
                    } else {
                        preferences.pin(url: entry.url, title: entry.title)
                    }
                }                 label: {
                    Image(systemName: pinned ? "star.fill" : "star")
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.borderless)
                .disabled(!pinned && !preferences.canPinAnother)
                .help(pinned ? "Remove from Favorites" : (preferences.canPinAnother ? "Add to Favorites" : "Favorites is full"))

                Button(role: .destructive) {
                    history.remove(url: entry.url)
                } label: {
                    Image(systemName: "trash")
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.borderless)
                .help("Remove from this session")
            } else {
                Text(entry.lastVisited.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovered ? Color.primary.opacity(0.06) : Color.clear)
        )
        .padding(.horizontal, 8)
        .onHover { inside in
            hoveredID = inside ? entry.id : (hoveredID == entry.id ? nil : hoveredID)
        }
    }

    private struct HistorySection: Identifiable {
        var id: String
        var title: String
        var entries: [HistoryEntry]
    }

    private var sections: [HistorySection] {
        let source = filtered
        var result: [HistorySection] = []
        result.reserveCapacity(8)
        for entry in source {
            let title = dayTitle(for: entry.lastVisited)
            if let index = result.indices.last, result[index].title == title {
                result[index].entries.append(entry)
            } else {
                result.append(HistorySection(id: title, title: title, entries: [entry]))
            }
        }
        return result
    }

    private func dayTitle(for date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if calendar.component(.year, from: date) == calendar.component(.year, from: Date()) {
            return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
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
