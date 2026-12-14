import AppKit
import SwiftUI

/// Hosts the setup view in a regular window. A menu-bar-only (LSUIElement) app
/// has to activate itself explicitly, or the window opens behind other apps.
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(state: AppState) {
        if window == nil {
            let hosting = NSHostingController(rootView: SetupView().environmentObject(state))
            // Use a fixed window size (the setup view scrolls if it grows). Letting the hosting controller drive the
            // window size (.preferredContentSize) with a full-size content view caused an
            // endless constraint-update loop and crashed the app.
            hosting.sizingOptions = []
            let window = NSWindow(contentViewController: hosting)
            window.setContentSize(NSSize(width: 500, height: 720))
            window.title = "Relay"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            // Only the title bar strip moves the window (see SetupView); dragging anywhere
            // else, e.g. selecting text in the token field, must not move it.
            window.isMovableByWindowBackground = false
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
