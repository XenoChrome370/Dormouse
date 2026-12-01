import SwiftUI

@main
struct DormouseApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            BrowserView()
                .environmentObject(appState)
                .task {
                    await appState.bootstrap()
                }
                .frame(minWidth: 900, minHeight: 600)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1180, height: 760)
        .commands {
            BrowserCommands(appState: appState)
        }

        Settings {
            SettingsView()
                .environmentObject(appState)
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        SettingsForm(
            contentRules: appState.contentRules,
            extensions: appState.extensions
        )
    }
}

private struct SettingsForm: View {
    @ObservedObject var contentRules: ContentRuleStore
    @ObservedObject var extensions: LazyExtensionManager

    var body: some View {
        Form {
            Section("Privacy") {
                LabeledContent("Content rules") {
                    Text(contentRules.isReady ? "Compiled" : (contentRules.lastError ?? "Pending"))
                }
                LabeledContent("Rust core") {
                    Text(RustBridge.version)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Extensions") {
                Toggle(
                    "Allow host-rule content script activation",
                    isOn: $extensions.hostActivationGloballyEnabled
                )
                Text("Default is tap-to-run. Host matching stays off until enabled.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(extensions.extensions) { ext in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(ext.title)
                            Text(ext.id)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(extensions.runtimeState(for: ext.id) == .dormant ? "dormant" : "active")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 320)
        .padding()
    }
}
