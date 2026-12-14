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
                if state.isEnabled && !state.hasAccessibility { accessibilityCard }
                telegramCard
                if state.batchedCount > 0 {
                    StatusLine(kind: .info, text: "\(state.batchedCount) new alert\(state.batchedCount == 1 ? "" : "s"), sending after \(GeneralSettings.format(seconds: state.batchDelay)) of quiet")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !state.outbox.isEmpty {
                    StatusLine(kind: .info, text: state.outboxNeedsConfirmation
                        ? "\(state.outbox.count) queued alert\(state.outbox.count == 1 ? "" : "s") need your OK in Settings"
                        : "\(state.outbox.count) alert\(state.outbox.count == 1 ? "" : "s") waiting to send")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let testResult { testResult.frame(maxWidth: .infinity, alignment: .leading) }
                actions
            }
        }
        .padding(14)
        .frame(width: 330)
        .background(GlassBackdrop())
        .task { _ = try? await state.refreshStatus() }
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
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let inHours = state.isWithinActiveHours(context.date)
            let active = state.isEnabled && inHours
            GlassCard(tint: active ? Theme.accent.opacity(0.35) : nil) {
                HStack(spacing: 12) {
                    Image(systemName: active ? "dot.radiowaves.left.and.right" : (state.isEnabled ? "moon.zzz" : "pause.circle"))
                        .font(.title2)
                        .symbolEffect(.variableColor.iterative, isActive: active)
                        .frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(active: active, inHours: inHours))
                            .font(.subheadline.weight(.semibold))
                        Text(subtitle(active: active, inHours: inHours))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .contentShape(.rect)
        .onTapGesture { state.isEnabled.toggle() }
    }

    private var watchedNames: String {
        let names = state.watchedApps.filter(\.isEnabled).map { $0.name.replacingOccurrences(of: "Microsoft ", with: "") }
        switch names.count {
        case 0: return "no apps"
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default: return "\(names.count) apps"
        }
    }

    private func title(active: Bool, inHours: Bool) -> String {
        if active { return "Watching \(watchedNames)" }
        if state.isEnabled && !inHours { return "Outside active hours" }
        return "Not watching"
    }

    private func subtitle(active: Bool, inHours: Bool) -> String {
        if active {
            return "New notifications are batched for \(GeneralSettings.format(seconds: state.batchDelay)) and sent to your phone."
        }
        if state.isEnabled && !inHours {
            return "Relay resumes at \(GeneralSettings.clock(state.activeStart))."
        }
        return "Turn Relay on when you step away from your Mac."
    }

    private var accessibilityCard: some View {
        GlassCard(tint: Color.orange.opacity(0.25)) {
            HStack(spacing: 12) {
                Image(systemName: "hand.raised.fill")
                    .font(.title3)
                    .foregroundStyle(.orange)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Allow Accessibility").font(.subheadline.weight(.semibold))
                    Text("Relay needs it to read Outlook and Teams notification banners.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Allow") { state.requestAccessibility() }
                    .buttonStyle(.glassProminent)
                    .tint(.orange)
            }
        }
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
                        Text("Connected to Telegram")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Telegram isn't set up").font(.subheadline.weight(.semibold))
                        Text("Connect once so Relay can message you.")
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
