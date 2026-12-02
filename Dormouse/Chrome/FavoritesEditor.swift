import SwiftUI

private struct FavoriteDraft: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var address: String
}

/// Name, address, order, and membership of the new-tab favorites.
@MainActor
struct FavoritesEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [FavoriteDraft]
    @State private var message: String?
    @FocusState private var focusedID: UUID?

    init() {
        _drafts = State(initialValue: BrowserPreferences.shared.pinnedShortcuts.map {
            FavoriteDraft(title: $0.title, address: $0.url)
        })
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                if drafts.isEmpty {
                    ContentUnavailableView {
                        Label("No Favorites", systemImage: "star")
                    } description: {
                        Text("Add a site to show it on the new tab.")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach($drafts) { draft in
                                row(draft)
                                if draft.wrappedValue.id != drafts.last?.id {
                                    Divider().padding(.leading, 14)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: 460, height: 420)
            .navigationTitle("Favorites")
            .navigationSubtitle("Only these sites appear on the new tab.")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { save() }
                        .keyboardShortcut(.defaultAction)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(action: add) {
                        Image(systemName: "plus")
                    }
                    .disabled(drafts.count >= SessionHistory.tileCap)
                    .help(addHelp)
                }
            }
        }
    }

    private var addHelp: String {
        drafts.count >= SessionHistory.tileCap
            ? "Favorites holds \(SessionHistory.tileCap) sites."
            : "Add a site"
    }

    private func row(_ draft: Binding<FavoriteDraft>) -> some View {
        let index = drafts.firstIndex { $0.id == draft.wrappedValue.id } ?? 0
        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: draft.title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                TextField("example.com", text: draft.address)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($focusedID, equals: draft.wrappedValue.id)
                    .autocorrectionDisabled()
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if drafts.count > 1 {
                VStack(spacing: 0) {
                    Button {
                        move(index, by: -1)
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 9, weight: .semibold))
                            .frame(width: 16, height: 14)
                    }
                    .buttonStyle(.borderless)
                    .disabled(index == 0)
                    .help("Move up")

                    Button {
                        move(index, by: 1)
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .frame(width: 16, height: 14)
                    }
                    .buttonStyle(.borderless)
                    .disabled(index == drafts.count - 1)
                    .help("Move down")
                }
            }

            Button(role: .destructive) {
                drafts.removeAll { $0.id == draft.wrappedValue.id }
            } label: {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.borderless)
            .help("Remove")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func move(_ index: Int, by delta: Int) {
        let next = index + delta
        guard drafts.indices.contains(index), drafts.indices.contains(next) else { return }
        drafts.swapAt(index, next)
    }

    private func add() {
        guard drafts.count < SessionHistory.tileCap else { return }
        let draft = FavoriteDraft(title: "", address: "")
        drafts.append(draft)
        DispatchQueue.main.async {
            focusedID = draft.id
        }
    }

    private func save() {
        if let message = BrowserPreferences.shared.replaceFavorites(
            drafts.map { (title: $0.title, address: $0.address) }
        ) {
            self.message = message
            return
        }
        dismiss()
    }
}
