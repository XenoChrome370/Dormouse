import SwiftUI

struct TabBar: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject var extensions: LazyExtensionManager
    @State private var openPopupID: String?

    var body: some View {
        Group {
            if tabs.useVerticalTabs {
                vertical
            } else {
                horizontal
            }
        }
    }

    private var horizontal: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(tabs.tabs) { tab in
                        TabChip(tab: tab, selected: tab.id == tabs.activeTabID) {
                            tabs.selectTab(tab.id)
                        } onClose: {
                            tabs.closeTab(tab.id)
                        }
                    }
                }
                .padding(.horizontal, 6)
            }

            extensionTray
            chromeButtons
        }
        .frame(height: 36)
        .background(Color.primary.opacity(0.03))
    }

    private var vertical: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(tabs.tabs) { tab in
                TabChip(tab: tab, selected: tab.id == tabs.activeTabID, compact: false) {
                    tabs.selectTab(tab.id)
                } onClose: {
                    tabs.closeTab(tab.id)
                }
            }
            Spacer(minLength: 0)
            extensionTray
            chromeButtons
        }
        .padding(8)
        .frame(width: 200)
        .background(Color.primary.opacity(0.03))
    }

    private var extensionTray: some View {
        HStack(spacing: 4) {
            ForEach(extensions.extensions) { ext in
                Button {
                    openPopupID = ext.id
                } label: {
                    Image(systemName: "puzzlepiece.extension")
                        .help(ext.title)
                }
                .buttonStyle(.plain)
                .popover(isPresented: Binding(
                    get: { openPopupID == ext.id },
                    set: { if !$0 { openPopupID = nil } }
                )) {
                    ExtensionPopupView(manager: extensions, extensionID: ext.id)
                }
            }
        }
        .padding(.horizontal, 6)
    }

    private var chromeButtons: some View {
        HStack(spacing: 8) {
            Button {
                tabs.toggleSplitView()
            } label: {
                Image(systemName: "rectangle.split.2x1")
            }
            .buttonStyle(.plain)
            .help("Toggle Split View (⌘⇧S)")

            Button {
                tabs.useVerticalTabs.toggle()
            } label: {
                Image(systemName: tabs.useVerticalTabs ? "rectangle.topthird.inset.filled" : "sidebar.left")
            }
            .buttonStyle(.plain)
            .help("Toggle vertical tabs")

            Button {
                tabs.newTab()
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.plain)
            .help("New Tab (⌘T)")
            .padding(.trailing, 8)
        }
    }
}

private struct TabChip: View {
    let tab: BrowserTab
    let selected: Bool
    var compact: Bool = true
    let onSelect: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if tab.isPrivate {
                Image(systemName: "eye.slash")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(tab.title)
                .lineLimit(1)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.plain)
            .opacity(selected ? 1 : 0.5)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, compact ? 6 : 8)
        .frame(maxWidth: compact ? 180 : .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(selected ? Color.primary.opacity(0.10) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }
}
