import SwiftUI

@main
struct DormouseApp: App {
    @NSApplicationDelegateAdaptor(DormouseAppDelegate.self) private var appDelegate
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
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 760)
        .commands {
            BrowserCommands()
        }
        .handlesExternalEvents(matching: Set(arrayLiteral: "*"))

        Settings {
            SettingsView()
                .environmentObject(appState)
        }
        .defaultSize(width: 800, height: 580)
        .windowResizability(.contentMinSize)
        // Settings reintroduces File → Close (⌘W) unless stripped per-scene.
        .commands {
            CommandGroup(replacing: .saveItem) {}
        }
    }

    @MainActor
    final class DormouseAppDelegate: NSObject, NSApplicationDelegate {
        func applicationDidResignActive(_ notification: Notification) {
            flushStores()
        }

        func applicationWillTerminate(_ notification: Notification) {
            flushStores()
        }

        private func flushStores() {
            SessionHistory.shared.flush()
            BookmarkManager.shared.flush()
            DownloadManager.shared.flush()
        }
    }
}
