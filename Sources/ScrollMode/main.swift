import AppKit
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let appState = AppState()
    private var menuBarController: MenuBarController?
    private var settingsWindowController: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()

        let settings = SettingsWindowController(appState: appState)
        self.settingsWindowController = settings

        let menuBar = MenuBarController(
            appState: appState,
            onOpenSettings: { [weak settings] in
                settings?.showWindow()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        self.menuBarController = menuBar

        appState.onShowInMenuBarChanged = { [weak menuBar] visible in
            menuBar?.setVisible(visible)
        }
        appState.onOpenSettings = { [weak settings] in
            settings?.showWindow()
        }

        if appState.showInMenuBar {
            NSApp.setActivationPolicy(.accessory)
        } else {
            NSApp.setActivationPolicy(.regular)
        }

        appState.start()

        // Show Settings window on launch if Accessibility permission isn't granted yet,
        // or if the menu bar icon is disabled so the user always has a visible interface.
        if !appState.permissionManager.isAccessibilityGranted || !appState.showInMenuBar {
            settings.showWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            settingsWindowController?.showWindow()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState.shutdown()
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings...", action: #selector(openSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Scroll Mode", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func openSettings() {
        settingsWindowController?.showWindow()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
