import SwiftUI

@main
struct RelayApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuContent()
                .environmentObject(state)
        } label: {
            Image(systemName: state.isEnabled ? "bell.badge.fill" : "bell.slash")
        }
        .menuBarExtraStyle(.menu)
    }
}
