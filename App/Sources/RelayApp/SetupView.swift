import SwiftUI

/// The Telegram part of Settings. Relay messages you through its shared bot:
/// connect once by pressing Start in Telegram, no bot or token needed.
struct TelegramSettings: View {
    @EnvironmentObject private var state: AppState

    @State private var pairing: RelayClient.Pairing?
    @State private var pairTask: Task<Void, Never>?
    @State private var status: StatusLine?
    @State private var isWorking = false
    @State private var isSending = false
    @State private var confirmDisconnect = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassCard(tint: state.isPaired ? Color.green.opacity(0.18) : nil) {
                if state.isPaired {
                    connectedCard
                } else if let pairing {
                    waitingCard(pairing)
                } else {
                    connectCard
                }
            }
            if state.isPaired && state.outboxNeedsConfirmation {
                GlassCard(tint: Color.orange.opacity(0.16)) { confirmQueuedCard }
            }
            if let status { status }
            if !state.outbox.isEmpty && !state.outboxNeedsConfirmation {
                StatusLine(kind: .info, text: state.isPaired
                    ? "\(state.outbox.count) alert\(state.outbox.count == 1 ? "" : "s") waiting to send. Relay retries with the next alert or when you open its menu."
                    : "\(state.outbox.count) alert\(state.outbox.count == 1 ? "" : "s") waiting. They'll be sent once Telegram is connected.")
            }
            Text("Alerts go through the Relay server to Telegram. The server forwards them and doesn't store them. You can also send /stop to the bot in Telegram at any time.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .animation(.smooth, value: state.isPaired)
        .animation(.smooth, value: pairing?.code)
        .task { _ = try? await state.refreshStatus() }
        .onDisappear { stopPairing() }
        .confirmationDialog("Disconnect Telegram?", isPresented: $confirmDisconnect) {
            Button("Disconnect", role: .destructive) { Task { await disconnect() } }
            if !state.outbox.isEmpty {
                Button("Disconnect and Delete Queued Alerts", role: .destructive) {
                    Task { await disconnect(discardQueued: true) }
                }
            }
        } message: {
            Text("Relay will say goodbye in your chat, stop sending alerts to it and turn relaying off. Queued alerts are kept, encrypted, for up to 24 hours until you connect again.")
        }
    }

    // MARK: States

    private var connectCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Connect Telegram", systemImage: "paperplane.fill")
                .font(.headline)
                .foregroundStyle(Theme.telegram)
            Text("Relay opens a chat with the Relay bot in Telegram. Press **Start** there and you're done.")
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await connect() }
            } label: {
                Label(isWorking ? "Opening Telegram…" : "Connect Telegram", systemImage: "link")
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.telegram)
            .disabled(isWorking)
        }
    }

    private func waitingCard(_ pairing: RelayClient.Pairing) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("In Telegram, press **Start**, check the code matches, then tap **Connect**.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(pairing.code)
                .font(.title2.monospaced().bold())
                .textSelection(.enabled)
                .accessibilityLabel("Pairing code \(pairing.code.map(String.init).joined(separator: " "))")
            HStack {
                Button("Open Telegram Again") { NSWorkspace.shared.open(pairing.link) }
                    .buttonStyle(.glass)
                Button("Cancel") { stopPairing() }
                    .buttonStyle(.glass)
            }
            Text("Telegram not opening? Send \"/start \(pairing.code)\" to @\(pairing.botUsername).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private var connectedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.chatName ?? "Telegram").font(.headline)
                    Text("Connected. Alerts arrive in your chat with the Relay bot.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Button(isSending ? "Sending…" : "Send Test Message") { Task { await sendTest() } }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.accent)
                    .disabled(isSending)
                Spacer()
                Button("Disconnect", role: .destructive) { confirmDisconnect = true }
                    .buttonStyle(.glass)
                    .tint(.red)
                    .disabled(isWorking)
            }
        }
    }

    private var confirmQueuedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Send \(state.outbox.count) queued alert\(state.outbox.count == 1 ? "" : "s") to \(state.chatName ?? "this chat")?", systemImage: "tray.full")
                .font(.headline)
            Text("They were queued while Relay wasn't connected. Only send them if \(state.chatName ?? "this chat") is your own Telegram account. If it isn't, disconnect.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Send") { Task { await state.confirmOutbox() } }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.accent)
                Button("Delete Them", role: .destructive) { state.discardOutbox() }
                    .buttonStyle(.glass)
                    .tint(.red)
            }
        }
    }

    // MARK: Actions

    private func connect() async {
        isWorking = true
        defer { isWorking = false }
        status = nil
        do {
            let pairing = try await state.beginPairing()
            self.pairing = pairing
            NSWorkspace.shared.open(pairing.link)
            pairTask = Task {
                do {
                    let paired = try await state.waitForPairing(until: pairing.expiresAt)
                    if paired {
                        status = StatusLine(kind: .success, text: "Connected. You'll get a confirmation in Telegram.")
                    } else if !Task.isCancelled {
                        status = StatusLine(kind: .failure, text: "The link expired. Click Connect Telegram to try again.")
                    }
                } catch is CancellationError {
                    // Cancelled by the user.
                } catch {
                    status = StatusLine(kind: .failure, text: error.localizedDescription)
                }
                self.pairing = nil
                pairTask = nil
            }
        } catch {
            status = StatusLine(kind: .failure, text: error.localizedDescription)
        }
    }

    private func stopPairing() {
        pairTask?.cancel()
        pairTask = nil
        pairing = nil
    }

    private func disconnect(discardQueued: Bool = false) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await state.disconnect(discardQueued: discardQueued)
            status = StatusLine(kind: .success, text: "Disconnected. Relaying is off.")
        } catch {
            status = StatusLine(kind: .failure, text: error.localizedDescription)
        }
    }

    private func sendTest() async {
        isSending = true
        defer { isSending = false }
        do {
            try await state.sendTestMessage()
            status = StatusLine(kind: .success, text: "Sent. Check Telegram on your phone.")
        } catch {
            status = StatusLine(kind: .failure, text: error.localizedDescription)
        }
    }
}

/// The settings window: General, Telegram and Apps tabs on a glass backdrop.
struct SetupView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case general, telegram, apps
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: "General"
            case .telegram: "Telegram"
            case .apps: "Apps"
            }
        }
        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .telegram: "paperplane"
            case .apps: "square.grid.2x2"
            }
        }
    }

    @EnvironmentObject private var state: AppState
    @State private var tab: Tab

    init(initialTab: Tab? = nil) {
        _tab = State(initialValue: initialTab ?? .general)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 44, height: 44)
                    Text("Relay Settings").font(.title2.bold())
                }
                GlassSegmentedPicker(
                    options: Tab.allCases,
                    selection: $tab,
                    title: \.title,
                    symbol: \.symbol,
                    accessibilityLabel: "Settings section"
                )
                Group {
                    switch tab {
                    case .general: GeneralSettings()
                    case .telegram: TelegramSettings()
                    case .apps: AppsSettings()
                    }
                }
                .transition(.opacity)
            }
            .padding(24)
            .padding(.top, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(GlassBackdrop())
        // The title bar is transparent and the content runs under it, so give that
        // strip an explicit drag handle. The traffic-light buttons sit above it.
        .overlay(alignment: .top) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .contentShape(.rect)
                .gesture(WindowDragGesture())
                .allowsWindowActivationEvents(true)
                .ignoresSafeArea()
        }
        .animation(.smooth, value: tab)
        .onAppear { if !state.isConfigured { tab = .telegram } }
    }
}
