import AppKit
import SwiftUI

private let favoriteBarInset: CGFloat = 6
private let favoriteChipGap: CGFloat = 2
private let favoriteOverflowWidth: CGFloat = 28

/// One row of saved sites under the toolbar. Click opens the page, ⌘-click
/// opens a new tab, and dragging reorders the row.
struct FavoritesBar: View {
    @ObservedObject var tabs: TabManager
    var palette: ChromePalette
    @ObservedObject private var preferences = BrowserPreferences.shared
    @State private var editingURL: String?

    var body: some View {
        GeometryReader { geo in
            let parts = layout(available: max(0, geo.size.width - favoriteBarInset * 2))
            HStack(spacing: favoriteChipGap) {
                ForEach(parts.visible) { item in
                    FavoriteChip(
                        tabs: tabs,
                        pin: item.pin,
                        width: item.width,
                        palette: palette,
                        editingURL: $editingURL
                    )
                }
                if !parts.hidden.isEmpty {
                    FavoritesOverflowButton(pins: parts.hidden, palette: palette) { pin, newTab in
                        openFavorite(pin, newTab: newTab, tabs: tabs)
                    }
                    .frame(width: favoriteOverflowWidth, height: 22)
                }
                Spacer(minLength: 0)
                    .contentShape(Rectangle())
                    .dropDestination(for: String.self) { items, _ in
                        guard let source = items.first,
                              preferences.pinnedShortcuts.contains(where: { $0.url == source })
                        else { return false }
                        preferences.moveFavoriteToEnd(source)
                        return true
                    }
            }
            .padding(.horizontal, favoriteBarInset)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
        }
        .frame(height: 30)
        .background(palette.bar)
        .overlay(alignment: .bottom) {
            ChromeHairline(progress: tabs, color: palette.separator)
        }
        .onChange(of: preferences.pinnedShortcuts) { _, pins in
            if let editingURL, !pins.contains(where: { $0.url == editingURL }) {
                self.editingURL = nil
            }
        }
    }

    /// Chips keep their natural width until the row runs out of room. The last
    /// place is reserved for the overflow chevron once something no longer fits.
    private func layout(available: CGFloat) -> FavoritesLayout {
        let pins = preferences.pinnedShortcuts
        var used: CGFloat = 0
        var chosen: [PlacedFavorite] = []
        for (index, pin) in pins.enumerated() {
            let natural = favoriteChipWidth(favoriteTitle(pin))
            let more = index < pins.count - 1
            let reserve = more ? favoriteChipGap + favoriteOverflowWidth : 0
            let gapBefore: CGFloat = chosen.isEmpty ? 0 : favoriteChipGap
            let room = available - used - gapBefore - reserve
            if room < 36 { break }
            let width = min(natural, room)
            if width + 0.5 < natural, !chosen.isEmpty { break }
            chosen.append(PlacedFavorite(pin: pin, width: width))
            used += gapBefore + width
        }
        return FavoritesLayout(visible: chosen, hidden: Array(pins.dropFirst(chosen.count)))
    }
}

private struct FavoritesLayout {
    var visible: [PlacedFavorite]
    var hidden: [PinnedShortcut]
}

private struct PlacedFavorite: Identifiable {
    var pin: PinnedShortcut
    var width: CGFloat
    var id: String { pin.url }
}

private struct FavoriteChip: View {
    @ObservedObject var tabs: TabManager
    var pin: PinnedShortcut
    var width: CGFloat
    var palette: ChromePalette
    @Binding var editingURL: String?
    @ObservedObject private var icons = BookmarkIcons.shared
    @State private var hovering = false
    @State private var targeted = false

    var body: some View {
        let title = favoriteTitle(pin)
        Button {
            openFavorite(pin, newTab: NSEvent.modifierFlags.contains(.command), tabs: tabs)
        } label: {
            HStack(spacing: 5) {
                glyph
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.label)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .frame(width: width, height: 22, alignment: .leading)
            .clipped()
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(hovering || targeted ? palette.hover : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(title + "\n" + pin.url)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.08), value: hovering)
        .contextMenu {
            Button("Open") {
                openFavorite(pin, newTab: false, tabs: tabs)
            }
            Button("Open in New Tab") {
                openFavorite(pin, newTab: true, tabs: tabs)
            }
            Divider()
            Button("Edit…") {
                let url = pin.url
                DispatchQueue.main.async { editingURL = url }
            }
            Button("Remove", role: .destructive) {
                if let url = URL(string: pin.url) {
                    BrowserPreferences.shared.unpin(url: url)
                }
            }
        }
        .draggable(pin.url) {
            Text(title)
                .font(.system(size: 12))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(palette.bar, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .dropDestination(for: String.self) { items, _ in
            guard let source = items.first,
                  source != pin.url,
                  BrowserPreferences.shared.pinnedShortcuts.contains(where: { $0.url == source })
            else { return false }
            BrowserPreferences.shared.moveFavorite(source, before: pin.url)
            return true
        } isTargeted: { targeted = $0 }
        .popover(isPresented: editPresented, arrowEdge: .bottom) {
            FavoriteEditor(pin: pin, prompt: "Edit Favorite")
        }
    }

    private var editPresented: Binding<Bool> {
        Binding(
            get: { editingURL == pin.url },
            set: { presented in
                if presented {
                    editingURL = pin.url
                } else if editingURL == pin.url {
                    editingURL = nil
                }
            }
        )
    }

    @ViewBuilder
    private var glyph: some View {
        if let url = URL(string: pin.url), let image = icons.image(for: url) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.medium)
                .frame(width: 16, height: 16)
        } else {
            ChromeMonogram(host: URL(string: pin.url)?.host ?? "", size: 16)
        }
    }
}

/// Name and address for one favorite. Shown from the star and from the bar.
struct FavoriteEditor: View {
    let originalURL: String
    let prompt: String
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var preferences = BrowserPreferences.shared
    @State private var title: String
    @State private var address: String
    @State private var message: String?
    @FocusState private var nameFocused: Bool

    init(pin: PinnedShortcut, prompt: String) {
        originalURL = pin.url
        self.prompt = prompt
        _title = State(initialValue: pin.title)
        _address = State(initialValue: pin.url)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(prompt)
                .font(.system(size: 13, weight: .semibold))
            TextField("Name", text: $title)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .focused($nameFocused)
                .autocorrectionDisabled()
                .onSubmit(save)
            TextField("example.com", text: $address)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .autocorrectionDisabled()
                .onSubmit(save)
            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Remove", role: .destructive) {
                    if let url = URL(string: originalURL) {
                        preferences.unpin(url: url)
                    }
                    dismiss()
                }
                .buttonStyle(.borderless)
                Spacer()
                Button("Done") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .frame(width: 280)
        .onAppear { nameFocused = true }
        .onChange(of: title) { _, _ in message = nil }
        .onChange(of: address) { _, _ in message = nil }
    }

    private func save() {
        if let message = preferences.updateFavorite(
            originalURL: originalURL,
            title: title,
            address: address
        ) {
            self.message = message
            return
        }
        dismiss()
    }
}

private struct FavoritesOverflowButton: NSViewRepresentable {
    var pins: [PinnedShortcut]
    var palette: ChromePalette
    var onOpen: (PinnedShortcut, Bool) -> Void

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton()
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.focusRingType = .none
        let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .bold)
        button.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "More favorites")?
            .withSymbolConfiguration(config)
        button.target = context.coordinator
        button.action = #selector(Coordinator.openMenu(_:))
        button.toolTip = "More favorites"
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.pins = pins
        context.coordinator.onOpen = onOpen
        button.contentTintColor = palette.isPrivate
            ? NSColor.white.withAlphaComponent(0.62)
            : .secondaryLabelColor
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(pins: pins, onOpen: onOpen)
    }

    final class Coordinator: NSObject {
        var pins: [PinnedShortcut]
        var onOpen: (PinnedShortcut, Bool) -> Void

        init(pins: [PinnedShortcut], onOpen: @escaping (PinnedShortcut, Bool) -> Void) {
            self.pins = pins
            self.onOpen = onOpen
        }

        @objc func openMenu(_ sender: NSButton) {
            MainActor.assumeIsolated {
                let menu = NSMenu()
                menu.autoenablesItems = false
                for pin in pins {
                    let item = NSMenuItem(
                        title: menuTitle(favoriteTitle(pin)),
                        action: #selector(choose(_:)),
                        keyEquivalent: ""
                    )
                    item.target = self
                    item.representedObject = pin.url
                    item.toolTip = pin.url
                    if let url = URL(string: pin.url),
                       let image = BookmarkIcons.shared.image(for: url)?.copy() as? NSImage {
                        image.size = NSSize(width: 16, height: 16)
                        image.isTemplate = false
                        item.image = image
                    }
                    menu.addItem(item)
                }
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.minY), in: sender)
            }
        }

        @objc private func choose(_ sender: NSMenuItem) {
            MainActor.assumeIsolated {
                guard let url = sender.representedObject as? String,
                      let pin = pins.first(where: { $0.url == url }) else { return }
                onOpen(pin, NSEvent.modifierFlags.contains(.command))
            }
        }

        private func menuTitle(_ title: String) -> String {
            if title.count <= 80 { return title }
            return String(title.prefix(79)) + "…"
        }
    }
}

/// Favicons for saved favorites. A copy lives next to the favorites file so the
/// bar still has icons after the in-memory tab cache is gone.
@MainActor
final class BookmarkIcons: ObservableObject {
    static let shared = BookmarkIcons()

    @Published private(set) var images: [String: NSImage] = [:]
    private var savedHosts: Set<String> = []
    private var pending: [URL] = []
    private var inflight: Set<String> = []

    func image(for url: URL) -> NSImage? {
        guard let host = FaviconStore.hostKey(url) else { return nil }
        return images[host]
    }

    /// Saved favicon file for a favorite, if one exists. The start page copies
    /// it beside its HTML; this does not fetch.
    func iconFile(for url: URL) -> URL? {
        guard let host = FaviconStore.hostKey(url),
              let file = Self.fileURL(host: host),
              FileManager.default.fileExists(atPath: file.path)
        else { return nil }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
        guard bytes > 32, bytes <= 64_000 else { return nil }
        return file
    }

    func sync(_ pins: [PinnedShortcut]) {
        var hosts = Set<String>()
        var urls: [URL] = []
        for pin in pins {
            guard let url = URL(string: pin.url), let host = FaviconStore.hostKey(url) else { continue }
            hosts.insert(host)
            urls.append(url)
        }
        savedHosts = hosts
        for host in Array(images.keys) where !hosts.contains(host) {
            images.removeValue(forKey: host)
        }
        pending.removeAll { url in
            guard let host = FaviconStore.hostKey(url) else { return true }
            return !hosts.contains(host)
        }
        pruneFiles(keeping: hosts)
        for url in urls {
            consider(url)
        }
    }

    /// A page icon arrived for a host. Keep it when that host is a favorite.
    func adopt(_ image: NSImage, host: String) {
        guard savedHosts.contains(host) else { return }
        if images[host] === image { return }
        images[host] = image
        write(image, host: host)
    }

    private func consider(_ url: URL) {
        guard let host = FaviconStore.hostKey(url) else { return }
        if images[host] != nil { return }
        if let disk = read(host: host) {
            images[host] = disk
            return
        }
        if let cached = FaviconStore.shared.cachedImage(for: url) {
            images[host] = cached
            write(cached, host: host)
            return
        }
        enqueue(url)
    }

    private func enqueue(_ url: URL) {
        guard let host = FaviconStore.hostKey(url) else { return }
        if inflight.contains(host) || pending.contains(where: { FaviconStore.hostKey($0) == host }) {
            return
        }
        pending.append(url)
        pump()
    }

    private func pump() {
        while inflight.count < 4, !pending.isEmpty {
            let url = pending.removeFirst()
            guard let host = FaviconStore.hostKey(url),
                  images[host] == nil,
                  savedHosts.contains(host)
            else { continue }
            inflight.insert(host)
            Task {
                await Task.yield()
                let image = await FaviconStore.shared.fetchIcon(for: url)
                self.inflight.remove(host)
                if let image, self.images[host] == nil, self.savedHosts.contains(host) {
                    self.images[host] = image
                    self.write(image, host: host)
                }
                self.pump()
            }
        }
    }

    private static var folder: URL {
        BrowserPreferences.supportDirectory
            .appendingPathComponent("Favicons", isDirectory: true)
    }

    private static func fileURL(host: String) -> URL? {
        guard host.range(of: #"^[a-z0-9.-]{1,253}$"#, options: .regularExpression) != nil,
              !host.contains("..")
        else { return nil }
        return folder.appendingPathComponent(host).appendingPathExtension("png")
    }

    private func read(host: String) -> NSImage? {
        guard let url = Self.fileURL(host: host) else { return nil }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        guard bytes > 32, bytes <= 64_000 else { return nil }
        guard let image = NSImage(contentsOf: url), image.isValid else { return nil }
        image.size = NSSize(width: 16, height: 16)
        image.isTemplate = false
        return image
    }

    private func write(_ image: NSImage, host: String) {
        guard let url = Self.fileURL(host: host),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:]),
              data.count <= 64_000
        else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: url, options: .atomic)
    }

    private func pruneFiles(keeping hosts: Set<String>) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: Self.folder,
            includingPropertiesForKeys: nil
        ) else { return }
        for file in files where file.pathExtension.lowercased() == "png" {
            let host = file.deletingPathExtension().lastPathComponent
            guard !hosts.contains(host) else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }
}

private func favoriteTitle(_ pin: PinnedShortcut) -> String {
    let title = pin.title.trimmingCharacters(in: .whitespacesAndNewlines)
    if !title.isEmpty { return title }
    if let host = URL(string: pin.url)?.host, !host.isEmpty { return host }
    return pin.url
}

private func favoriteChipWidth(_ title: String) -> CGFloat {
    let font = NSFont.systemFont(ofSize: 12)
    let text = ceil((title as NSString).size(withAttributes: [.font: font]).width)
    return min(156, max(36, text + 37))
}

@MainActor
private func openFavorite(_ pin: PinnedShortcut, newTab: Bool, tabs: TabManager) {
    guard let url = URL(string: pin.url) else { return }
    if newTab {
        tabs.newTab(
            privateBrowsing: tabs.activeTab?.isPrivate == true,
            url: url,
            focusOmnibox: false
        )
    } else {
        tabs.navigateActive(to: pin.url)
    }
}
