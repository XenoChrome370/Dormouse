import AppKit
import SwiftUI

struct DownloadsPanel: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject private var manager = DownloadManager.shared
    var tabID: UUID

    @State private var query = ""
    @State private var hoveredID: UUID?
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if filtered.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(filtered) { item in
                            row(item)
                        }
                    }
                    .padding(.bottom, 12)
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
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Downloads")
                        .font(.system(size: 22, weight: .semibold))
                    Text("Saved in your Downloads folder.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Show Folder") {
                    manager.openFolder()
                }
                Button("Clear Finished", role: .destructive) {
                    manager.clearFinished()
                }
                .disabled(!manager.downloads.contains { $0.status != .inProgress })
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Search downloads", text: $query)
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
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(.secondary)
            Text(query.isEmpty ? "No downloads yet" : "No matches")
                .font(.headline)
            Text(query.isEmpty
                 ? "Files you download from pages will appear here."
                 : "Try a different filename or site.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ item: BrowserDownload) -> some View {
        let hovered = hoveredID == item.id
        let sourceHost = URL(string: item.sourceURL)?.host ?? ""
        return HStack(spacing: 10) {
            Image(systemName: icon(for: item.status))
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(item.status == .failed ? Color.red : Color.secondary)
                .frame(width: 24, height: 24)
            Button {
                open(item)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.filename)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if item.status == .inProgress {
                        if let progress = item.progress {
                            ProgressView(value: progress)
                                .progressViewStyle(.linear)
                        } else {
                            ProgressView()
                                .progressViewStyle(.linear)
                        }
                    } else {
                        Text(detail(for: item, sourceHost: sourceHost))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canOpen(item))
            .help(item.destinationPath ?? item.sourceURL)

            if hovered {
                if item.status == .inProgress {
                    Button(role: .destructive) {
                        manager.cancel(item.id)
                    } label: {
                        Image(systemName: "xmark")
                            .frame(width: 16, height: 16)
                    }
                    .buttonStyle(.borderless)
                    .help("Cancel download")
                } else {
                    if canOpen(item) {
                        Button {
                            manager.reveal(item.id)
                        } label: {
                            Image(systemName: "folder")
                                .frame(width: 16, height: 16)
                        }
                        .buttonStyle(.borderless)
                        .help("Show in Finder")
                    }
                    Button(role: .destructive) {
                        manager.removeFromList(item.id)
                    } label: {
                        Image(systemName: "trash")
                            .frame(width: 16, height: 16)
                    }
                    .buttonStyle(.borderless)
                    .help("Remove from list")
                }
            } else {
                Text(item.startedAt.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovered ? Color.primary.opacity(0.06) : Color.clear)
        )
        .padding(.horizontal, 8)
        .onHover { inside in
            hoveredID = inside ? item.id : (hoveredID == item.id ? nil : hoveredID)
        }
    }

    private var filtered: [BrowserDownload] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return manager.downloads }
        return manager.downloads.filter {
            $0.filename.lowercased().contains(needle)
                || $0.sourceURL.lowercased().contains(needle)
                || ($0.errorMessage?.lowercased().contains(needle) ?? false)
        }
    }

    private func detail(for item: BrowserDownload, sourceHost: String) -> String {
        switch item.status {
        case .completed:
            guard canOpen(item) else { return "File not found" }
            return sourceHost.isEmpty ? "Downloaded" : sourceHost
        case .failed:
            return item.errorMessage ?? "Download failed"
        case .cancelled:
            return "Cancelled"
        case .interrupted:
            return "Interrupted"
        case .inProgress:
            return sourceHost
        }
    }

    private func icon(for status: DownloadStatus) -> String {
        switch status {
        case .inProgress: return "arrow.down.circle"
        case .completed: return "checkmark.circle"
        case .failed: return "exclamationmark.circle"
        case .cancelled: return "xmark.circle"
        case .interrupted: return "pause.circle"
        }
    }

    private func canOpen(_ item: BrowserDownload) -> Bool {
        guard item.status == .completed, let url = item.fileURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private func open(_ item: BrowserDownload) {
        guard canOpen(item) else { return }
        manager.open(item.id)
    }
}
