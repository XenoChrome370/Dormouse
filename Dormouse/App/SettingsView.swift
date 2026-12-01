import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var prefs = BrowserPreferences.shared
    @State private var selection: SettingsPane = .general

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $selection) { pane in
                Label(pane.title, systemImage: pane.systemImage)
                    .tag(pane)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 220)
            .listStyle(.sidebar)
        } detail: {
            Group {
                switch selection {
                case .general:
                    GeneralSettingsPane(prefs: prefs)
                case .privacy:
                    PrivacySettingsPane(
                        prefs: prefs,
                        contentRules: appState.contentRules
                    )
                case .shortcuts:
                    ShortcutsSettingsPane()
                case .addOns:
                    ExtensionsSettingsPane(manager: appState.extensions)
                case .about:
                    AboutSettingsPane()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(24)
            .navigationTitle(selection.title)
        }
        .frame(minWidth: 640, minHeight: 420)
    }
}

private enum SettingsPane: String, CaseIterable, Identifiable, Hashable {
    case general, privacy, shortcuts, addOns, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .privacy: return "Privacy"
        case .shortcuts: return "Shortcuts"
        case .addOns: return "Extensions"
        case .about: return "About"
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .privacy: return "hand.raised"
        case .shortcuts: return "keyboard"
        case .addOns: return "puzzlepiece.extension"
        case .about: return "info.circle"
        }
    }
}

// MARK: - General

private struct GeneralSettingsPane: View {
    @ObservedObject var prefs: BrowserPreferences

    var body: some View {
        Form {
            Section {
                Picker("Search engine", selection: $prefs.searchEngine) {
                    ForEach(SearchEngine.allCases) { engine in
                        Text(engine.title).tag(engine)
                    }
                }
                .pickerStyle(.menu)

                Text(prefs.searchEngine.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Search")
            } footer: {
                Text("Omnibox queries use this engine. Bangs like !g / !ddg still override.")
            }

            Section("Tabs") {
                Toggle("Use vertical tabs", isOn: Binding(
                    get: { prefs.useVerticalTabs },
                    set: { newValue in
                        prefs.useVerticalTabs = newValue
                        FocusedBrowser.tabs?.useVerticalTabs = newValue
                    }
                ))
                Text("Sidebar tab strip instead of the top Chrome-style strip.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Privacy

private struct PrivacySettingsPane: View {
    @ObservedObject var prefs: BrowserPreferences
    @ObservedObject var contentRules: ContentRuleStore
    @State private var isRecompiling = false

    var body: some View {
        Form {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Content blocking")
                        Text(statusLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    statusBadge
                }

                Button {
                    Task {
                        isRecompiling = true
                        await contentRules.prepare(force: true)
                        isRecompiling = false
                    }
                } label: {
                    if isRecompiling {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("Recompile filter lists")
                    }
                }
                .disabled(isRecompiling)
            } header: {
                Text("Blocking")
            } footer: {
                Text("Filters compile in Rust to native WKContentRuleList — no persistent JS interceptor.")
            }

            Section {
                Toggle("Block third-party cookies", isOn: $prefs.blockThirdPartyCookies)
                LabeledContent("Intelligent Tracking Prevention") {
                    Text("On")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("User agent") {
                    Text("Safari-compatible")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Defaults")
            } footer: {
                Text("Cookie policy applies to new pages. Existing tabs keep their current WebKit store.")
            }

            if let error = contentRules.lastError {
                Section("Diagnostics") {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var statusLine: String {
        if contentRules.isReady {
            return contentRules.lastError ?? "Compiled and installed in WebKit"
        }
        return contentRules.lastError ?? "Compiling…"
    }

    @ViewBuilder
    private var statusBadge: some View {
        let ready = contentRules.isReady
        Text(ready ? "Ready" : "Pending")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(ready ? Color.green.opacity(0.18) : Color.orange.opacity(0.18))
            )
            .foregroundStyle(ready ? Color.green : Color.orange)
    }
}

// MARK: - Shortcuts

private struct ShortcutsSettingsPane: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Keyboard shortcuts")
                    .font(.title2.weight(.semibold))
                Text("Chrome-style bindings. Ctrl+Tab works even when the menu isn’t focused.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                ForEach(KeyboardShortcuts.catalog, id: \.group) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.group)
                            .font(.headline)
                        VStack(spacing: 0) {
                            ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                                HStack {
                                    Text(item.action)
                                    Spacer()
                                    Text(item.keys)
                                        .font(.system(.body, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(Color.primary.opacity(0.06))
                                        )
                                }
                                .padding(.vertical, 8)
                                if item.action != section.items.last?.action {
                                    Divider()
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor))
                        )
                    }
                }
            }
            .frame(maxWidth: 520, alignment: .leading)
        }
    }
}

// MARK: - Extensions

private struct ExtensionsSettingsPane: View {
    @ObservedObject var manager: LazyExtensionManager

    var body: some View {
        Form {
            Section {
                Toggle(
                    "Allow host-rule content script activation",
                    isOn: $manager.hostActivationGloballyEnabled
                )
            } header: {
                Text("Activation")
            } footer: {
                Text("Off by default. Extensions stay dormant until you open their popup, unless host matching is enabled.")
            }

            Section("Installed") {
                if manager.extensions.isEmpty {
                    Text("No bundled extensions found.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(manager.extensions) { ext in
                        HStack(spacing: 12) {
                            Image(systemName: "puzzlepiece.extension")
                                .foregroundStyle(.secondary)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ext.title)
                                Text(ext.id)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            let active = manager.runtimeState(for: ext.id) != .dormant
                            Text(active ? "Active" : "Dormant")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(active ? Color.green : Color.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - About

private struct AboutSettingsPane: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Dormouse")
                        .font(.title.weight(.semibold))
                    Text("Privacy-first WebKit browser")
                        .foregroundStyle(.secondary)
                    Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            LabeledContent("Rust core") {
                Text(RustBridge.version)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            LabeledContent("Engine") {
                Text("WKWebView")
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Extension model") {
                Text("Lazy MV3 metadata")
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .frame(maxWidth: 480, alignment: .leading)
    }
}
