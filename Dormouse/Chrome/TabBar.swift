import SwiftUI

struct TabBar: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject var extensions: LazyExtensionManager
    @State private var openPopupID: String?
    @State private var hoveredTabID: UUID?

    var body: some View {
        Group {
            if tabs.useVerticalTabs {
                vertical
            } else {
                horizontal
            }
        }
        // One sheet host — avoid per-button `.popover` which trips AppKit layout exceptions.
        .sheet(item: Binding(
            get: { openPopupID.map(ExtensionSheetItem.init(id:)) },
            set: { openPopupID = $0?.id }
        )) { item in
            ExtensionPopupView(manager: extensions, extensionID: item.id)
                .id(item.id)
                .frame(width: 360, height: 480)
        }
    }

    private var horizontal: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(tabs.tabs) { tab in
                            ChromeTab(
                                tab: tab,
                                selected: tab.id == tabs.activeTabID,
                                hovered: hoveredTabID == tab.id,
                                compact: true
                            ) {
                                tabs.selectTab(tab.id)
                            } onClose: {
                                tabs.closeTab(tab.id)
                            }
                            .id(tab.id)
                            .transition(Self.horizontalTabTransition)
                            .onHover { hovering in
                                hoveredTabID = hovering ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID)
                            }
                        }
                    }
                    .padding(.leading, 8)
                    .padding(.trailing, 4)
                    .animation(TabManager.tabStripAnimation, value: tabs.tabs.map(\.id))
                }
                .onChange(of: tabs.activeTabID) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }

            Button {
                tabs.newTab()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("New Tab (⌘T)")
            .padding(.trailing, 8)

            Spacer(minLength: 0)
        }
        .frame(height: 36)
        .background(ChromeTheme.tabStripBackground)
    }

    private var vertical: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(tabs.tabs) { tab in
                            ChromeTab(
                                tab: tab,
                                selected: tab.id == tabs.activeTabID,
                                hovered: hoveredTabID == tab.id,
                                compact: false
                            ) {
                                tabs.selectTab(tab.id)
                            } onClose: {
                                tabs.closeTab(tab.id)
                            }
                            .id(tab.id)
                            .transition(Self.verticalTabTransition)
                            .onHover { hovering in
                                hoveredTabID = hovering ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID)
                            }
                        }
                    }
                    .padding(.top, 8)
                    .animation(TabManager.tabStripAnimation, value: tabs.tabs.map(\.id))
                }
                .onChange(of: tabs.activeTabID) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }

            Button {
                tabs.newTab()
            } label: {
                Label("New tab", systemImage: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("New Tab (⌘T)")
            .padding(.horizontal, 6)

            Spacer(minLength: 8)

            extensionTray
                .padding(.horizontal, 6)
            verticalChromeButtons
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
        }
        .frame(width: 220)
        .background(ChromeTheme.tabStripBackground)
    }

    private static var horizontalTabTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity
                .combined(with: .scale(scale: 0.92, anchor: .leading))
                .combined(with: .offset(x: -8)),
            removal: .opacity
                .combined(with: .scale(scale: 0.82, anchor: .leading))
                .combined(with: .offset(y: 6))
        )
    }

    private static var verticalTabTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity
                .combined(with: .move(edge: .top))
                .combined(with: .scale(scale: 0.96, anchor: .top)),
            removal: .opacity
                .combined(with: .scale(scale: 0.9, anchor: .leading))
                .combined(with: .offset(x: -12))
        )
    }

    private var extensionTray: some View {
        HStack(spacing: 2) {
            ForEach(extensions.extensions) { ext in
                Button {
                    openPopupID = ext.id
                } label: {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(ext.title)
            }
        }
    }

    private var verticalChromeButtons: some View {
        HStack(spacing: 4) {
            ChromeIconButton(systemName: "rectangle.split.2x1", help: "Toggle Split View (⌘⇧S)") {
                tabs.toggleSplitView()
            }
            ChromeIconButton(
                systemName: "rectangle.topthird.inset.filled",
                help: "Toggle vertical tabs"
            ) {
                tabs.useVerticalTabs.toggle()
            }
        }
        .padding(.top, 4)
    }
}

/// Extension icons + window chrome actions that sit to the right of the omnibox (Chrome layout).
struct ToolbarTrailingActions: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject var extensions: LazyExtensionManager
    @State private var openPopupID: String?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(extensions.extensions) { ext in
                Button {
                    openPopupID = ext.id
                } label: {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(ext.title)
            }

            ChromeIconButton(systemName: "rectangle.split.2x1", help: "Toggle Split View (⌘⇧S)") {
                tabs.toggleSplitView()
            }
            ChromeIconButton(
                systemName: tabs.useVerticalTabs ? "rectangle.topthird.inset.filled" : "sidebar.left",
                help: "Toggle vertical tabs"
            ) {
                tabs.useVerticalTabs.toggle()
            }
        }
        .sheet(item: Binding(
            get: { openPopupID.map(ExtensionSheetItem.init(id:)) },
            set: { openPopupID = $0?.id }
        )) { item in
            ExtensionPopupView(manager: extensions, extensionID: item.id)
                .id(item.id)
                .frame(width: 360, height: 480)
        }
    }
}

enum ChromeTheme {
    static let tabStripBackground = Color.primary.opacity(0.055)
    static let activeTabFill = Color(nsColor: .windowBackgroundColor)
    static let inactiveTabHover = Color.primary.opacity(0.06)
    static let omniboxFill = Color.primary.opacity(0.07)
    static let omniboxFocusedStroke = Color.accentColor.opacity(0.55)
    static let progress = Color(red: 0.26, green: 0.52, blue: 0.96)
}

struct ChromeIconButton: View {
    let systemName: String
    var help: String = ""
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(disabled ? .tertiary : .secondary)
                .frame(width: 32, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }
}

private struct ExtensionSheetItem: Identifiable {
    let id: String
}

private struct ChromeTab: View {
    let tab: BrowserTab
    let selected: Bool
    let hovered: Bool
    var compact: Bool = true
    let onSelect: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            favicon
            Text(tab.title.isEmpty ? "New Tab" : tab.title)
                .lineLimit(1)
                .font(.system(size: 12, weight: selected ? .medium : .regular))
                .foregroundStyle(selected ? .primary : .secondary)

            Spacer(minLength: 0)

            if selected || hovered || !compact {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("Close Tab")
                .transition(.opacity.combined(with: .scale(scale: 0.6)))
            } else if tab.isLoading {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 14, height: 14)
            }
        }
        .padding(.horizontal, compact ? 10 : 10)
        .padding(.vertical, compact ? 7 : 8)
        .frame(minWidth: compact ? 120 : nil, idealWidth: compact ? 200 : nil, maxWidth: compact ? 240 : .infinity, alignment: .leading)
        .background(tabBackground)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }

    @ViewBuilder
    private var favicon: some View {
        if tab.isPrivate {
            Image(systemName: "eye.slash")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 14, height: 14)
                .help("Private tab")
        } else if let host = tab.url?.host, let letter = host.first {
            Text(String(letter).uppercased())
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 14, height: 14)
                .background(Circle().fill(ChromeTheme.progress.opacity(0.85)))
        } else {
            Image(systemName: "globe")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 14, height: 14)
        }
    }

    @ViewBuilder
    private var tabBackground: some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 8 : 8, style: .continuous)
        if selected {
            shape.fill(ChromeTheme.activeTabFill)
        } else if hovered {
            shape.fill(ChromeTheme.inactiveTabHover)
        } else {
            shape.fill(Color.clear)
        }
    }
}
