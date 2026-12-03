import SwiftUI

struct BookmarksPanel: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject private var manager = BookmarkManager.shared
    var tabID: UUID

    @State private var query = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        let visibleBookmarks = filtered
        VStack(alignment: .leading, spacing: 0) {
            header
            if visibleBookmarks.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 12)], spacing: 12) {
                        ForEach(visibleBookmarks) { bookmark in
                            BookmarkCard(bookmark: bookmark) {
                                tabs.focusPane(tabID)
                                tabs.newTab(url: bookmark.url, focusOmnibox: false)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: ChromePalette.windowBackground))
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
            Text("Bookmarks")
                .font(.system(size: 22, weight: .semibold))
            Text("Favorites saved on this Mac.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Search bookmarks", text: $query)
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
            if let storageError = manager.storageError {
                Text(storageError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "star")
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(.secondary)
            Text(query.isEmpty ? "No bookmarks yet" : "No matches")
                .font(.headline)
            Text(query.isEmpty
                 ? "Use the star beside the address to save a favorite."
                 : "Try a different title or site.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var filtered: [Bookmark] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return manager.bookmarks }
        return manager.bookmarks.filter {
            $0.title.lowercased().contains(needle)
                || $0.host.lowercased().contains(needle)
                || $0.url.absoluteString.lowercased().contains(needle)
        }
    }

    private struct BookmarkCard: View {
        let bookmark: Bookmark
        let open: () -> Void
        @State private var isHovered = false

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    ChromeMonogram(host: bookmark.host, size: 28)
                    Spacer()
                    if isHovered {
                        Button(role: .destructive) {
                            BookmarkManager.shared.remove(bookmark)
                        } label: {
                            Image(systemName: "trash")
                                .frame(width: 16, height: 16)
                        }
                        .buttonStyle(.borderless)
                        .help("Remove bookmark")
                    }
                }
                Text(bookmark.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(bookmark.host)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(12)
            .frame(height: 112)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.08) : Color.primary.opacity(0.04))
            )
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .onHover { isHovered = $0 }
        }
    }
}
