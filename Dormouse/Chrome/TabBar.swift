import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TabBar: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject var extensions: LazyExtensionManager
    @State private var openPopupID: String?
    @State private var hoveredTabID: UUID?
    @State private var draggingTabID: UUID?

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
        .onChange(of: extensions.pendingPopupExtensionID) { _, newID in
            guard let newID else { return }
            openPopupID = newID
            extensions.pendingPopupExtensionID = nil
        }
    }

    private var horizontal: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(Array(tabs.tabs.enumerated()), id: \.element.id) { index, tab in
                            let selected = tab.id == tabs.activeTabID
                            let showDivider = !selected
                                && tabs.activeTabID != tabs.tabs[safe: index + 1]?.id
                                && index < tabs.tabs.count - 1

                            ChromeTab(
                                tab: tab,
                                selected: selected,
                                hovered: hoveredTabID == tab.id,
                                compact: true,
                                onSelect: { tabs.selectTab(tab.id) },
                                onClose: { tabs.closeTab(tab.id) },
                                onCloseOthers: { tabs.closeOtherTabs(keeping: tab.id) },
                                onCloseToRight: { tabs.closeTabsToTheRight(of: tab.id) },
                                onReload: {
                                    tabs.selectTab(tab.id)
                                    tabs.reload()
                                },
                                onCopyURL: {
                                    guard let url = tab.url else { return }
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                                },
                                onDuplicate: {
                                    tabs.newTab(privateBrowsing: tab.isPrivate, url: tab.url, focusOmnibox: false)
                                }
                            )
                            .id(tab.id)
                            .opacity(draggingTabID == tab.id ? 0.45 : 1)
                            .transition(Self.horizontalTabTransition)
                            .onHover { hovering in
                                hoveredTabID = hovering ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID)
                            }
                            .onDrag {
                                draggingTabID = tab.id
                                return NSItemProvider(object: tab.id.uuidString as NSString)
                            }
                            .onDrop(of: [UTType.text], delegate: TabReorderDropDelegate(
                                targetID: tab.id,
                                draggingTabID: $draggingTabID,
                                onMove: { source in
                                    tabs.moveTab(from: source, to: tab.id)
                                }
                            ))

                            if showDivider {
                                Rectangle()
                                    .fill(Color.primary.opacity(0.12))
                                    .frame(width: 1, height: 16)
                                    .padding(.vertical, 10)
                            }
                        }
                    }
                    .padding(.leading, 6)
                    .padding(.trailing, 2)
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
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(ChromeHoverCircleStyle())
            .help("New Tab (⌘T)")
            .padding(.leading, 2)

            // Double-click empty strip → new tab (Chrome habit).
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    tabs.newTab()
                }
                .onDrop(of: [UTType.text], isTargeted: nil) { _ in
                    draggingTabID = nil
                    return false
                }

            Spacer(minLength: 0)
        }
        .frame(height: 38)
        .padding(.trailing, 8)
        .padding(.top, 1)
        .background(stripBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
        }
    }

    private var vertical: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(tabs.tabs) { tab in
                            ChromeTab(
                                tab: tab,
                                selected: tab.id == tabs.activeTabID,
                                hovered: hoveredTabID == tab.id,
                                compact: false,
                                onSelect: { tabs.selectTab(tab.id) },
                                onClose: { tabs.closeTab(tab.id) },
                                onCloseOthers: { tabs.closeOtherTabs(keeping: tab.id) },
                                onCloseToRight: { tabs.closeTabsToTheRight(of: tab.id) },
                                onReload: {
                                    tabs.selectTab(tab.id)
                                    tabs.reload()
                                },
                                onCopyURL: {
                                    guard let url = tab.url else { return }
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                                },
                                onDuplicate: {
                                    tabs.newTab(privateBrowsing: tab.isPrivate, url: tab.url, focusOmnibox: false)
                                }
                            )
                            .id(tab.id)
                            .opacity(draggingTabID == tab.id ? 0.45 : 1)
                            .transition(Self.verticalTabTransition)
                            .onHover { hovering in
                                hoveredTabID = hovering ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID)
                            }
                            .onDrag {
                                draggingTabID = tab.id
                                return NSItemProvider(object: tab.id.uuidString as NSString)
                            }
                            .onDrop(of: [UTType.text], delegate: TabReorderDropDelegate(
                                targetID: tab.id,
                                draggingTabID: $draggingTabID,
                                onMove: { source in
                                    tabs.moveTab(from: source, to: tab.id)
                                }
                            ))
                        }
                    }
                    .padding(.horizontal, 6)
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
        .background(stripBackground)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(width: 1)
        }
    }

    private var stripBackground: Color {
        if tabs.activeTab?.isPrivate == true {
            return ChromeTheme.privateTabStripBackground
        }
        return ChromeTheme.tabStripBackground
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
            ForEach(extensions.toolbarExtensions) { ext in
                Button {
                    openPopupID = ext.id
                } label: {
                    ExtensionIconView(iconPath: ext.iconPath, size: 14, badgeText: ext.badgeText)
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
            ChromeIconButton(
                systemName: "rectangle.split.2x1",
                help: "Toggle Split View (⌘⇧S)",
                emphasized: tabs.isSplitViewEnabled
            ) {
                tabs.toggleSplitView()
            }
            ChromeIconButton(
                systemName: "rectangle.topthird.inset.filled",
                help: "Toggle vertical tabs",
                emphasized: true
            ) {
                tabs.useVerticalTabs.toggle()
            }
            ChromeOverflowMenu(tabs: tabs)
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
            ForEach(extensions.toolbarExtensions) { ext in
                Button {
                    openPopupID = ext.id
                } label: {
                    ExtensionIconView(iconPath: ext.iconPath, size: 16, badgeText: ext.badgeText)
                        .frame(width: 32, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(ext.title)
            }

            ChromeIconButton(
                systemName: "rectangle.split.2x1",
                help: "Toggle Split View (⌘⇧S)",
                emphasized: tabs.isSplitViewEnabled
            ) {
                tabs.toggleSplitView()
            }
            ChromeIconButton(
                systemName: tabs.useVerticalTabs ? "rectangle.topthird.inset.filled" : "sidebar.left",
                help: "Toggle vertical tabs"
            ) {
                tabs.useVerticalTabs.toggle()
            }
            ChromeOverflowMenu(tabs: tabs)
        }
        .sheet(item: Binding(
            get: { openPopupID.map(ExtensionSheetItem.init(id:)) },
            set: { openPopupID = $0?.id }
        )) { item in
            ExtensionPopupView(manager: extensions, extensionID: item.id)
                .id(item.id)
                .frame(width: 360, height: 480)
        }
        .onChange(of: extensions.pendingPopupExtensionID) { _, newID in
            guard let newID else { return }
            openPopupID = newID
            extensions.pendingPopupExtensionID = nil
        }
    }
}

/// Chrome ⋮ app menu — settings, zoom, window actions without extra processes.
struct ChromeOverflowMenu: View {
    @ObservedObject var tabs: TabManager

    var body: some View {
        Menu {
            Button("New Tab") { tabs.newTab() }
            Button("New Private Tab") { tabs.newTab(privateBrowsing: true) }
            Divider()
            Button("Find…") {
                NotificationCenter.default.post(name: .dormouseToggleFindBar, object: tabs)
            }
            Button("Zoom In") { tabs.adjustZoom(0.1) }
            Button("Zoom Out") { tabs.adjustZoom(-0.1) }
            Button("Actual Size") { tabs.resetZoom() }
            Divider()
            Button(tabs.isSplitViewEnabled ? "Exit Split View" : "Split View") {
                tabs.toggleSplitView()
            }
            Button(tabs.useVerticalTabs ? "Horizontal Tabs" : "Vertical Tabs") {
                tabs.useVerticalTabs.toggle()
            }
            Divider()
            Button("Copy Current URL") { tabs.copyActiveURL() }
                .disabled(tabs.activeTab?.url == nil)
            Button("Settings…") {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
        } label: {
            Image(systemName: "ellipsis.vertical")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 28)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("Customize and control Dormouse")
    }
}

enum ChromeTheme {
    static let tabStripBackground = Color.primary.opacity(0.06)
    static let privateTabStripBackground = Color(red: 0.42, green: 0.36, blue: 0.62).opacity(0.18)
    static let privateChromeBackground = Color(red: 0.42, green: 0.36, blue: 0.62).opacity(0.08)
    static let activeTabFill = Color(nsColor: .windowBackgroundColor)
    static let inactiveTabHover = Color.primary.opacity(0.07)
    static let omniboxFill = Color.primary.opacity(0.075)
    static let omniboxFocusedStroke = Color(red: 0.26, green: 0.52, blue: 0.96).opacity(0.65)
    static let findBarBackground = Color(nsColor: .controlBackgroundColor)
    static let progress = Color(red: 0.26, green: 0.52, blue: 0.96)
    static let buttonHover = Color.primary.opacity(0.08)
}

struct ChromeIconButton: View {
    let systemName: String
    var help: String = ""
    var disabled: Bool = false
    var emphasized: Bool = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: emphasized ? .semibold : .regular))
                .foregroundStyle(disabled ? AnyShapeStyle(.tertiary) : AnyShapeStyle(emphasized ? Color.accentColor : Color.secondary))
                .frame(width: 32, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovering && !disabled ? ChromeTheme.buttonHover : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.1), value: hovering)
    }
}

private struct ChromeHoverCircleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Circle()
                    .fill(configuration.isPressed ? ChromeTheme.buttonHover : Color.clear)
            )
            .contentShape(Circle())
    }
}

private struct ExtensionSheetItem: Identifiable {
    let id: String
}

private struct TabReorderDropDelegate: DropDelegate {
    let targetID: UUID
    @Binding var draggingTabID: UUID?
    let onMove: (UUID) -> Void

    func dropEntered(info: DropInfo) {
        guard let draggingTabID,
              draggingTabID != targetID
        else { return }
        onMove(draggingTabID)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingTabID = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func validateDrop(info: DropInfo) -> Bool {
        true
    }
}

private struct ChromeTab: View {
    let tab: BrowserTab
    let selected: Bool
    let hovered: Bool
    var compact: Bool = true
    let onSelect: () -> Void
    let onClose: () -> Void
    let onCloseOthers: () -> Void
    let onCloseToRight: () -> Void
    let onReload: () -> Void
    let onCopyURL: () -> Void
    let onDuplicate: () -> Void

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
                        .background(
                            Circle()
                                .fill(Color.primary.opacity(hovered || selected ? 0.1 : 0.06))
                        )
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
        .padding(.top, compact ? 8 : 8)
        .padding(.bottom, compact ? (selected ? 9 : 7) : 8)
        .frame(
            minWidth: compact ? 112 : nil,
            idealWidth: compact ? 184 : nil,
            maxWidth: compact ? 220 : .infinity,
            alignment: .leading
        )
        .background(tabBackground)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("Reload", action: onReload)
            if tab.url != nil {
                Button("Copy Link", action: onCopyURL)
                Button("Duplicate Tab", action: onDuplicate)
            }
            Divider()
            Button("Close Tab", action: onClose)
            Button("Close Other Tabs", action: onCloseOthers)
            if compact {
                Button("Close Tabs to the Right", action: onCloseToRight)
            }
        }
        .animation(.easeOut(duration: 0.12), value: selected)
        .animation(.easeOut(duration: 0.12), value: hovered)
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
                .background(Circle().fill(faviconColor(for: host)))
        } else {
            Image(systemName: "globe")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 14, height: 14)
        }
    }

    @ViewBuilder
    private var tabBackground: some View {
        if compact {
            // Flush selected tab into the toolbar — Chrome’s signature strip cue.
            let shape = UnevenRoundedRectangle(
                topLeadingRadius: 8,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 8,
                style: .continuous
            )
            if selected {
                shape
                    .fill(ChromeTheme.activeTabFill)
                    .shadow(color: Color.black.opacity(0.04), radius: 0.5, y: -0.5)
            } else if hovered {
                shape.fill(ChromeTheme.inactiveTabHover)
            } else {
                shape.fill(Color.clear)
            }
        } else {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            if selected {
                shape.fill(ChromeTheme.activeTabFill)
            } else if hovered {
                shape.fill(ChromeTheme.inactiveTabHover)
            } else {
                shape.fill(Color.clear)
            }
        }
    }

    /// Cheap deterministic hue — no network favicon fetch, keeps memory flat.
    private func faviconColor(for host: String) -> Color {
        var hash: UInt64 = 5381
        for byte in host.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        let hue = Double(hash % 360) / 360.0
        return Color(hue: hue, saturation: 0.48, brightness: 0.72)
    }
}
