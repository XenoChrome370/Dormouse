import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TabBar: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject var extensions: LazyExtensionManager
    var rulesReady: Bool = true
    var rulesHelp: String = "Compiling content rules…"
    var leadingInset: CGFloat = 8
    var topInset: CGFloat = 0
    @State private var openPopupID: String?
    @State private var hoveredTabID: UUID?
    @State private var draggingTabID: UUID?
    @State private var hoveringNewTab = false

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
            WindowDragArea()
                .frame(width: max(leadingInset, 0))

            // Fits the tabs beside the + when there's room; scrolls once they overflow.
            // Measuring the row to size the scroll view collapsed it to zero.
            ViewThatFits(in: .horizontal) {
                relaxedStrip
                scrollingStrip
            }
        }
        .frame(height: 42)
        .background(stripBackground.animation(.easeOut(duration: 0.18), value: tabs.activeTab?.isPrivate == true))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
        }
    }

    /// Ideal width is the tabs plus a minimum drag region, so ViewThatFits can tell when it no longer fits.
    private var relaxedStrip: some View {
        HStack(spacing: 0) {
            tabRow
            newTabButton
            Spacer(minLength: 28)
                .background(WindowDragArea(onDoubleClick: { tabs.newTab() }))
                .onDrop(of: [UTType.text], isTargeted: nil) { _ in
                    draggingTabID = nil
                    return false
                }
        }
    }

    private var scrollingStrip: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    tabRow
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: tabs.activeTabID) { _, id in
                    guard let id else { return }
                    // The newest tab sits at the end; centering it leaves it clipped under the +.
                    let anchor: UnitPoint = tabs.tabs.last?.id == id ? .trailing : .center
                    proxy.scrollTo(id, anchor: anchor)
                }
            }
            newTabButton
            WindowDragArea(onDoubleClick: { tabs.newTab() })
                .frame(width: 20)
        }
    }

    private var newTabButton: some View {
        ChromeIconButton(systemName: "plus", help: "New Tab (⌘T)") {
            tabs.newTab()
        }
    }

    private var tabRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(tabs.tabs.enumerated()), id: \.element.id) { index, tab in
                let selected = tab.id == tabs.activeTabID
                let showDivider = !selected
                    && tabs.activeTabID != tabs.tabs[safe: index + 1]?.id
                    && index < tabs.tabs.count - 1

                tabButton(tab, compact: true)
                    .id(tab.id)

                if showDivider {
                    Rectangle()
                        .fill(Color.primary.opacity(0.10))
                        .frame(width: 1, height: 16)
                }
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 2)
        .animation(TabManager.tabStripAnimation, value: tabs.tabs.map(\.id))
    }

    private func tabButton(_ tab: BrowserTab, compact: Bool) -> some View {
        ChromeTab(
            tab: tab,
            selected: tab.id == tabs.activeTabID,
            hovered: hoveredTabID == tab.id,
            compact: compact,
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
        .opacity(draggingTabID == tab.id ? 0.45 : 1)
        .transition(compact ? Self.horizontalTabTransition : Self.verticalTabTransition)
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

    private var vertical: some View {
        VStack(alignment: .leading, spacing: 0) {
            WindowDragArea()
                .frame(height: max(topInset, 6))

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(tabs.tabs) { tab in
                            tabButton(tab, compact: false)
                                .id(tab.id)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 4)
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
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(hoveringNewTab ? ChromeTheme.buttonHover : Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoveringNewTab = $0 }
            .help("New Tab (⌘T)")
            .padding(.horizontal, 6)
            .padding(.top, 2)

            Spacer(minLength: 8)

            if !rulesReady || !extensions.toolbarExtensions.isEmpty {
                Divider().padding(.horizontal, 10)
            }
            if !rulesReady {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Compiling filters")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .help(rulesHelp)
                .padding(.horizontal, 12)
                .padding(.top, 6)
            }
            extensionTray
                .padding(.horizontal, 6)
                .padding(.top, 4)
            verticalChromeButtons
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
        }
        .frame(width: 216)
        .background(stripBackground.animation(.easeOut(duration: 0.18), value: tabs.activeTab?.isPrivate == true))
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
                ExtensionToolbarButton(ext: ext, iconSize: 14) {
                    openPopupID = ext.id
                }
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
                .frame(width: 32, height: 28)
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
                ExtensionToolbarButton(ext: ext, iconSize: 16) {
                    openPopupID = ext.id
                }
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
                .frame(width: 32, height: 28)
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

/// App menu. An AppKit button, because SwiftUI's borderless `Menu` collapses to the glyph's intrinsic size.
struct ChromeOverflowMenu: NSViewRepresentable {
    @ObservedObject var tabs: TabManager

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton()
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        button.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "Menu")?
            .withSymbolConfiguration(config)
        button.contentTintColor = .secondaryLabelColor
        button.target = context.coordinator
        button.action = #selector(Coordinator.openMenu(_:))
        button.toolTip = "Customize and control Dormouse"
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.tabs = tabs
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(tabs: tabs)
    }

    @MainActor
    final class Coordinator: NSObject {
        var tabs: TabManager
        private var actions: [Int: () -> Void] = [:]

        init(tabs: TabManager) {
            self.tabs = tabs
        }

        @objc func openMenu(_ sender: NSButton) {
            let menu = NSMenu()
            menu.autoenablesItems = false
            actions.removeAll()
            func add(_ title: String, enabled: Bool = true, _ action: @escaping () -> Void) {
                let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
                item.target = self
                item.tag = actions.count
                item.isEnabled = enabled
                actions[item.tag] = action
                menu.addItem(item)
            }
            add("New Tab") { [weak self] in self?.tabs.newTab() }
            add("New Private Tab") { [weak self] in self?.tabs.newTab(privateBrowsing: true) }
            menu.addItem(.separator())
            add("Find…") { [weak self] in
                guard let self else { return }
                NotificationCenter.default.post(name: .dormouseToggleFindBar, object: self.tabs)
            }
            add("History") { [weak self] in
                guard let self else { return }
                NotificationCenter.default.post(name: .dormouseShowHistory, object: self.tabs)
            }
            add("Zoom In") { [weak self] in self?.tabs.adjustZoom(0.1) }
            add("Zoom Out") { [weak self] in self?.tabs.adjustZoom(-0.1) }
            add("Actual Size") { [weak self] in self?.tabs.resetZoom() }
            menu.addItem(.separator())
            add(tabs.isSplitViewEnabled ? "Exit Split View" : "Split View") { [weak self] in
                self?.tabs.toggleSplitView()
            }
            add(tabs.useVerticalTabs ? "Horizontal Tabs" : "Vertical Tabs") { [weak self] in
                self?.tabs.useVerticalTabs.toggle()
            }
            menu.addItem(.separator())
            add("Copy Current URL", enabled: tabs.activeTab?.url != nil) { [weak self] in
                self?.tabs.copyActiveURL()
            }
            add("Settings…") {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
        }

        @objc private func run(_ sender: NSMenuItem) {
            actions[sender.tag]?()
        }
    }
}

enum ChromeTheme {
    static let tabStripBackground = Color.primary.opacity(0.06)
    static let privateTabStripBackground = Color(red: 0.42, green: 0.36, blue: 0.62).opacity(0.18)
    static let privateChromeBackground = Color(red: 0.42, green: 0.36, blue: 0.62).opacity(0.08)
    static let activeTabFill = Color(nsColor: .windowBackgroundColor)
    static let inactiveTabHover = Color.primary.opacity(0.07)
    static let omniboxFill = Color.primary.opacity(0.075)
    static let omniboxFocusedStroke = Color.accentColor.opacity(0.85)
    static let privateAccent = Color(red: 0.45, green: 0.38, blue: 0.72)
    static let findBarBackground = Color(nsColor: .windowBackgroundColor)
    static let progress = Color.accentColor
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

private struct ExtensionToolbarButton: View {
    let ext: ExtensionMetadata
    var iconSize: CGFloat = 16
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ExtensionIconView(iconPath: ext.iconPath, size: iconSize, badgeText: ext.badgeText)
                .frame(width: 32, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovering ? ChromeTheme.buttonHover : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(ext.title)
        .animation(.easeOut(duration: 0.1), value: hovering)
    }
}

/// Transparent strip that drags the window. Double-click can open a tab.
private struct WindowDragArea: NSViewRepresentable {
    var onDoubleClick: (() -> Void)?

    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.onDoubleClick = onDoubleClick
        return view
    }

    func updateNSView(_ view: DragView, context: Context) {
        view.onDoubleClick = onDoubleClick
    }

    final class DragView: NSView {
        var onDoubleClick: (() -> Void)?

        override var mouseDownCanMoveWindow: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            bounds.contains(point) ? self : nil
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount >= 2 {
                onDoubleClick?()
                return
            }
            window?.performDrag(with: event)
        }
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
    @ObservedObject private var favicons = FaviconStore.shared
    @State private var hoveringClose = false

    var body: some View {
        HStack(spacing: 6) {
            favicon
            Text(tab.title.isEmpty ? "New Tab" : tab.title)
                .lineLimit(1)
                .font(.system(size: 12, weight: selected ? .medium : .regular))
                .foregroundStyle(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.68)))

            Spacer(minLength: 0)

            if selected || hovered {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .background(
                            Circle()
                                .fill(hoveringClose ? Color.primary.opacity(0.14) : Color.clear)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { hoveringClose = $0 }
                .help("Close Tab")
            } else if tab.isLoading {
                // Static dot — a spinning ProgressView wakes a timer for every background tab.
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 6, height: 6)
                    .frame(width: 16, height: 16)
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
        .help(tabHelp)
        .onTapGesture(perform: onSelect)
        .contextMenu {
            if tab.page == .web {
                Button("Reload", action: onReload)
                if tab.url != nil {
                    Button("Copy Link", action: onCopyURL)
                    Button("Duplicate Tab", action: onDuplicate)
                }
                Divider()
            }
            Button("Close Tab", action: onClose)
            Button("Close Other Tabs", action: onCloseOthers)
            if compact {
                Button("Close Tabs to the Right", action: onCloseToRight)
            }
        }
        .animation(.easeOut(duration: 0.12), value: selected)
        .animation(.easeOut(duration: 0.12), value: hovered)
    }

    private var tabHelp: String {
        if tab.page == .history { return "History" }
        if let host = tab.url?.host, !tab.title.isEmpty {
            return "\(tab.title) — \(host)"
        }
        return tab.title.isEmpty ? "New Tab" : tab.title
    }

    @ViewBuilder
    private var favicon: some View {
        if tab.page == .history {
            Image(systemName: "clock")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
        } else if let image = favicons.images[tab.id] {
            Image(nsImage: image)
                .resizable()
                .interpolation(.medium)
                .frame(width: 16, height: 16)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        } else if tab.isPrivate && tab.url == nil {
            Image(systemName: "eye.slash")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
                .help("Private tab")
        } else if let host = tab.url?.host, let letter = host.first {
            Text(String(letter).uppercased())
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 16, height: 16)
                .background(Circle().fill(faviconColor(for: host)))
        } else if tab.isPrivate {
            Image(systemName: "eye.slash")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
        } else {
            Image(systemName: "globe")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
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
                    .overlay(alignment: .bottom) {
                        // Cover the strip hairline so the active tab reads as part of the toolbar.
                        Rectangle()
                            .fill(ChromeTheme.activeTabFill)
                            .frame(height: 1)
                            .offset(y: 1)
                    }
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
