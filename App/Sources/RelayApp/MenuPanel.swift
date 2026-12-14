import SwiftUI

/// The panel that drops down from the menu bar icon.
struct MenuPanel: View {
    @EnvironmentObject private var state: AppState
    @State private var testResult: StatusLine?
    @State private var isSending = false

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            VStack(spacing: 12) {
                header
                relayCard
                telegramCard
                if let testResult { testResult.frame(maxWidth: .infinity, alignment: .leading) }
                actions
            }
        }
        .padding(14)
        .frame(width: 330)
        .background(GlassBackdrop())
        .animation(.smooth, value: state.isEnabled)
        .animation(.smooth, value: testResult?.text)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("Relay").font(.headline)
                Text(state.isEnabled ? "On, relaying to Telegram" : "Paused")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Relay Enabled", isOn: $state.isEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .tint(Theme.accent)
        }
    }

    private var relayCard: some View {
        GlassCard(tint: state.isEnabled ? Theme.accent.opacity(0.35) : nil) {
            HStack(spacing: 12) {
                Image(systemName: state.isEnabled ? "dot.radiowaves.left.and.right" : "pause.circle")
                    .font(.title2)
                    .symbolEffect(.variableColor.iterative, isActive: state.isEnabled)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.isEnabled ? "Watching Outlook and Teams" : "Not watching")
                        .font(.subheadline.weight(.semibold))
                    Text(state.isEnabled
                         ? "New notifications are batched and sent to your phone."
                         : "Turn Relay on when you step away from your Mac.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .contentShape(.rect)
        .onTapGesture { state.isEnabled.toggle() }
    }

    @ViewBuilder
    private var telegramCard: some View {
        GlassCard {
            HStack(spacing: 12) {
                Image(systemName: "paperplane.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.telegram)
                    .frame(width: 30)
                if state.isConfigured {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.chatName ?? "Telegram chat")
                            .font(.subheadline.weight(.semibold))
                        Text(state.botUsername.map { "via @\($0)" } ?? "Connected")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Telegram isn't set up").font(.subheadline.weight(.semibold))
                        Text("Connect a bot so Relay can message you.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button("Set Up") { openSetup() }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accent)
                }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button {
                Task { await sendTest() }
            } label: {
                Label(isSending ? "Sending…" : "Send Test", systemImage: "paperplane")
            }
            .disabled(!state.isConfigured || isSending)

            Button {
                openSetup()
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .keyboardShortcut(",")

            Spacer()

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .help("Quit Relay")
            .keyboardShortcut("q")
        }
        .buttonStyle(.glass)
        .controlSize(.large)
    }

    private func openSetup() {
        SettingsWindowController.shared.show(state: state)
    }

    private func sendTest() async {
        isSending = true
        defer { isSending = false }
        do {
            try await state.sendTestMessage()
            testResult = StatusLine(kind: .success, text: "Test sent. Check your phone.")
        } catch {
            testResult = StatusLine(kind: .failure, text: error.localizedDescription)
        }
    }
}
