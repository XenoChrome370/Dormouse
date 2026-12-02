import AppKit
import SwiftUI
import WebKit

/// Canonical Chrome-style keyboard bindings for the shell.
enum KeyboardShortcuts {
    static let catalog: [(group: String, items: [(keys: String, action: String)])] = [
        (
            "Tabs",
            [
                ("⌘T", "New Tab"),
                ("⌘⇧N", "New Private Tab"),
                ("⌘W", "Close Tab"),
                ("⌘⇧T", "Reopen Closed Tab"),
                ("⌘⇧]", "Next Tab"),
                ("⌘⇧[", "Previous Tab"),
                ("⌃Tab", "Next Tab"),
                ("⌃⇧Tab", "Previous Tab"),
                ("⌘1 … ⌘8", "Jump to Tab 1–8"),
                ("⌘9", "Jump to Last Tab"),
            ]
        ),
        (
            "Navigation",
            [
                ("⌘L", "Focus Omnibox"),
                ("⌘R", "Reload"),
                ("⌘.", "Stop Loading"),
                ("⌘[", "Back"),
                ("⌘]", "Forward"),
                ("⌘F", "Find in Page"),
                ("⌘G", "Find Next"),
                ("⌘⇧G", "Find Previous"),
                ("⌘Y", "History"),
                ("⌘⇧C", "Copy Current URL"),
            ]
        ),
        (
            "View",
            [
                ("⌘+", "Zoom In"),
                ("⌘-", "Zoom Out"),
                ("⌘0", "Actual Size"),
            ]
        ),
        (
            "Window",
            [
                ("⌘⇧W", "Close Window"),
                ("⌘⇧S", "Toggle Split View"),
                ("⌘⇧B", "Toggle Vertical Tabs"),
                ("⌘,", "Settings"),
            ]
        ),
        (
            "Extensions",
            [
                ("⌘⇧E", "Sample extension popup"),
            ]
        ),
    ]
}

struct BrowserCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Tab") {
                FocusedBrowser.tabs?.newTab()
            }
            .keyboardShortcut("t", modifiers: .command)

            Button("New Private Tab") {
                FocusedBrowser.tabs?.newTab(privateBrowsing: true)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button("Reopen Closed Tab") {
                _ = FocusedBrowser.tabs?.reopenClosedTab()
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])

            Button("New Window") {
                openWindow(id: "browser")
            }
            .keyboardShortcut("n", modifiers: .command)
        }

        CommandMenu("Tab") {
            Button("Select Next Tab") {
                FocusedBrowser.tabs?.selectNextTab()
            }
            .keyboardShortcut("]", modifiers: [.command, .shift])

            Button("Select Previous Tab") {
                FocusedBrowser.tabs?.selectPreviousTab()
            }
            .keyboardShortcut("[", modifiers: [.command, .shift])

            Divider()

            ForEach(1...8, id: \.self) { index in
                Button("Tab \(index)") {
                    FocusedBrowser.tabs?.selectTab(atOneBasedIndex: index)
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index)")), modifiers: .command)
            }

            Button("Last Tab") {
                FocusedBrowser.tabs?.selectTab(atOneBasedIndex: 9)
            }
            .keyboardShortcut("9", modifiers: .command)
        }

        // Strip File → Close / Save. ⌘W is handled in BrowserKeyMonitor so WKWebView
        // focus and SwiftUI’s buggy saveItem replacement can’t close the window.
        CommandGroup(replacing: .saveItem) {
            Button("Close Tab") {
                FocusedBrowser.tabs?.closeActiveTab()
            }

            Button("Close Window") {
                NSApp.keyWindow?.performClose(nil)
            }
            .keyboardShortcut("w", modifiers: [.command, .shift])
        }

        CommandGroup(after: .sidebar) {
            Button("Focus Location Bar") {
                if let tabs = FocusedBrowser.tabs {
                    NotificationCenter.default.post(name: .dormouseFocusLocationBar, object: tabs)
                } else {
                    NotificationCenter.default.post(name: .dormouseFocusLocationBar, object: nil)
                }
            }
            .keyboardShortcut("l", modifiers: .command)

            Button("Find…") {
                if let tabs = FocusedBrowser.tabs {
                    NotificationCenter.default.post(name: .dormouseToggleFindBar, object: tabs)
                } else {
                    NotificationCenter.default.post(name: .dormouseToggleFindBar, object: nil)
                }
            }
            .keyboardShortcut("f", modifiers: .command)

            Button("Find Next") {
                if let tabs = FocusedBrowser.tabs {
                    NotificationCenter.default.post(name: .dormouseFindNext, object: tabs)
                } else {
                    NotificationCenter.default.post(name: .dormouseFindNext, object: nil)
                }
            }
            .keyboardShortcut("g", modifiers: .command)

            Button("Find Previous") {
                if let tabs = FocusedBrowser.tabs {
                    NotificationCenter.default.post(name: .dormouseFindPrevious, object: tabs)
                } else {
                    NotificationCenter.default.post(name: .dormouseFindPrevious, object: nil)
                }
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])

            Button("Reload This Page") {
                FocusedBrowser.tabs?.reload()
            }
            .keyboardShortcut("r", modifiers: .command)

            Button("Stop Loading") {
                FocusedBrowser.tabs?.stopLoading()
            }
            .keyboardShortcut(".", modifiers: .command)

            Button("Back") {
                FocusedBrowser.tabs?.goBack()
            }
            .keyboardShortcut("[", modifiers: .command)

            Button("Forward") {
                FocusedBrowser.tabs?.goForward()
            }
            .keyboardShortcut("]", modifiers: .command)

            Button("Copy Current URL") {
                FocusedBrowser.tabs?.copyActiveURL()
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])

            Divider()

            Button("Zoom In") {
                FocusedBrowser.tabs?.adjustZoom(0.1)
            }
            .keyboardShortcut("=", modifiers: .command)

            Button("Zoom Out") {
                FocusedBrowser.tabs?.adjustZoom(-0.1)
            }
            .keyboardShortcut("-", modifiers: .command)

            Button("Actual Size") {
                FocusedBrowser.tabs?.resetZoom()
            }
            .keyboardShortcut("0", modifiers: .command)

            Divider()

            Button("Toggle Split View") {
                FocusedBrowser.tabs?.toggleSplitView()
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])

            Button("Toggle Vertical Tabs") {
                FocusedBrowser.tabs?.useVerticalTabs.toggle()
            }
            .keyboardShortcut("b", modifiers: [.command, .shift])
        }

        CommandMenu("History") {
            Button("Show All History") {
                if let tabs = FocusedBrowser.tabs {
                    NotificationCenter.default.post(name: .dormouseShowHistory, object: tabs)
                } else {
                    NotificationCenter.default.post(name: .dormouseShowHistory, object: nil)
                }
            }
            .keyboardShortcut("y", modifiers: .command)
        }
    }
}

/// Shortcuts SwiftUI Commands can’t own reliably (⌘W vs system Close, Ctrl+Tab).
@MainActor
enum BrowserKeyMonitor {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Caps Lock / Fn bits must not block ⌘W matching.
            let flags = event.modifierFlags
                .intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            let key = event.charactersIgnoringModifiers?.lowercased()

            // ⌘W → close tab in browser windows (never the window).
            if flags == .command, key == "w" {
                if keyWindowHostsBrowserContent(), let tabs = FocusedBrowser.tabs {
                    tabs.closeActiveTab()
                    return nil
                }
                return event
            }

            // ⌘⇧W → close window (Chrome-style).
            if flags == [.command, .shift], key == "w" {
                NSApp.keyWindow?.performClose(nil)
                return nil
            }

            // ⌘⇧T → reopen. The menu item's enabled state is not observable, so a
            // disabled command never receives the key after a tab is closed.
            if flags == [.command, .shift], key == "t" {
                if keyWindowHostsBrowserContent(), let tabs = FocusedBrowser.tabs {
                    _ = tabs.reopenClosedTab()
                    return nil
                }
                return event
            }

            // Zoom. ⌘+ is Shift+= on a US keyboard, and the menu shortcut does not
            // fire while a page is first responder.
            if keyWindowHostsBrowserContent(), let tabs = FocusedBrowser.tabs {
                if flags == .command, key == "0" {
                    tabs.resetZoom()
                    return nil
                }
                if flags == .command, key == "-" {
                    tabs.adjustZoom(-0.1)
                    return nil
                }
                if (flags == .command && (key == "=" || key == "+"))
                    || (flags == [.command, .shift] && (key == "=" || key == "+"))
                {
                    tabs.adjustZoom(0.1)
                    return nil
                }
            }

            // Ctrl+Tab / Ctrl+Shift+Tab — Chrome quick switch (exact modifiers only).
            if (flags == .control || flags == [.control, .shift]),
               event.charactersIgnoringModifiers == "\t",
               keyWindowHostsBrowserContent(),
               let tabs = FocusedBrowser.tabs
            {
                if flags.contains(.shift) {
                    tabs.selectPreviousTab()
                } else {
                    tabs.selectNextTab()
                }
                return nil
            }

            // Extension commands (e.g. ⌘⇧E from manifest `commands`).
            if keyWindowHostsBrowserContent(),
               let key,
               let extensions = FocusedBrowser.extensions,
               extensions.handleKeyEvent(flags: flags, key: key)
            {
                return nil
            }

            return event
        }
    }

    /// Settings / panels keep normal ⌘W; only windows hosting page content are tabs.
    /// Extension popup sheets also embed WKWebView — don't treat those as the tab strip.
    private static func keyWindowHostsBrowserContent() -> Bool {
        guard let window = NSApp.keyWindow else { return false }
        // Sheets / panels attached to the browser shouldn't steal ⌘W from Close.
        if window.isSheet { return false }
        guard let root = window.contentView else { return false }
        return containsBrowserHost(root)
    }

    private static func containsBrowserHost(_ view: NSView) -> Bool {
        // WebViewHost wraps WKWebView in WKContainerView; detect either.
        if view is WKWebView { return true }
        if String(describing: type(of: view)).contains("WKContainerView") { return true }
        for child in view.subviews where containsBrowserHost(child) {
            return true
        }
        return false
    }
}

typealias TabSwitchKeyMonitor = BrowserKeyMonitor
