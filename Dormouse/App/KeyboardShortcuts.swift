import AppKit
import SwiftUI

/// Global application shortcuts (Helium-style keyboard workflow).
enum KeyboardShortcuts {
    static func install(appState: AppState) {
        // Wired through SwiftUI `.commands` in DormouseApp — this type holds
        // the canonical key-binding documentation for the shell.
        _ = appState
    }
}

struct BrowserCommands: Commands {
    @ObservedObject var appState: AppState

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Tab") {
                appState.tabs.newTab()
            }
            .keyboardShortcut("t", modifiers: .command)

            Button("New Private Tab") {
                appState.tabs.newTab(privateBrowsing: true)
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
        }

        CommandGroup(after: .sidebar) {
            Button("Close Tab") {
                appState.tabs.closeActiveTab()
            }
            .keyboardShortcut("w", modifiers: .command)

            Button("Focus Location Bar") {
                NotificationCenter.default.post(name: .dormouseFocusLocationBar, object: nil)
            }
            .keyboardShortcut("l", modifiers: .command)

            Button("Toggle Split View") {
                appState.tabs.toggleSplitView()
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])

            Button("Back") {
                appState.tabs.goBack()
            }
            .keyboardShortcut("[", modifiers: .command)

            Button("Forward") {
                appState.tabs.goForward()
            }
            .keyboardShortcut("]", modifiers: .command)

            Button("Toggle Vertical Tabs") {
                appState.tabs.useVerticalTabs.toggle()
            }
            .keyboardShortcut("b", modifiers: [.command, .shift])
        }
    }
}
