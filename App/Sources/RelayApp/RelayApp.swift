import SwiftUI

@main
struct RelayApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuPanel()
                .environmentObject(state)
        } label: {
            Image(nsImage: MenuBarIcon.image(enabled: state.isEnabled))
        }
        .menuBarExtraStyle(.window)
    }
}
