import SwiftUI

struct MenuContent: View {
    @EnvironmentObject private var state: AppState
    @State private var lastTestResult: String?

    var body: some View {
        Toggle("Relay Enabled", isOn: $state.isEnabled)
            .keyboardShortcut("e")

        Text(state.isEnabled ? "Watching for Outlook and Teams notifications" : "Paused: notifications are ignored")

        if !state.isConfigured {
            Text("⚠️ Telegram is not set up")
        }

        Divider()

        Button("Send Test Message") {
            Task { await sendTest() }
        }
        .disabled(!state.isConfigured)

        if let lastTestResult {
            Text(lastTestResult)
        }

        Divider()

        Button("Settings…") {
            SettingsWindowController.shared.show(state: state)
        }
        .keyboardShortcut(",")

        Button("Quit Relay") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private func sendTest() async {
        do {
            try await state.sendTestMessage()
            lastTestResult = "Test sent ✓"
        } catch {
            lastTestResult = "Test failed: \(error.localizedDescription)"
        }
    }
}
