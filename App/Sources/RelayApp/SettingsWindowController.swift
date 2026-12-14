import AppKit
import SwiftUI

/// Hosts the settings view in a regular window. A menu-bar-only (LSUIElement) app
/// has to activate itself explicitly, or the window opens behind other apps.
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(state: AppState) {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView().environmentObject(state))
            let window = NSWindow(contentViewController: hosting)
            window.title = "Relay Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
