import SwiftUI

@main
struct DormouseApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup(id: "browser") {
            BrowserView()
                .environmentObject(appState)
                .task {
                    BrowserKeyMonitor.install()
                    await appState.bootstrap()
                }
                .frame(minWidth: 900, minHeight: 600)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1180, height: 760)
        .commands {
            BrowserCommands()
        }
        .handlesExternalEvents(matching: Set(arrayLiteral: "*"))

        Settings {
            SettingsView()
                .environmentObject(appState)
        }
        // Settings reintroduces File → Close (⌘W) unless stripped per-scene.
        .commands {
            CommandGroup(replacing: .saveItem) {}
        }
    }
}
