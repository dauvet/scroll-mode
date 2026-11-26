import AppKit
import SwiftUI

/// Manages the Settings window lazily so no SwiftUI/AppKit window hierarchy stays in RAM when closed.
@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let appState: AppState

    public init(appState: AppState) {
        self.appState = appState
        super.init()
    }

    public func showWindow() {
        NSApp.setActivationPolicy(.regular)

        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let rootView = SettingsRootView(appState: appState)
        let hosting = NSHostingController(rootView: rootView)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 420),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Scroll Mode"
        win.isReleasedWhenClosed = false
        win.center()
        win.contentViewController = hosting
        win.delegate = self

        self.window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func windowWillClose(_ notification: Notification) {
        window?.contentViewController = nil
        window = nil
        if appState.showInMenuBar {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
