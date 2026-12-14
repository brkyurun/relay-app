import SwiftUI

/// Settings: appearance, plus the guided Telegram setup (connect a bot,
/// link your chat, send a test) and bot management (change or remove).
struct SetupView: View {
    @EnvironmentObject private var state: AppState

    @State private var tokenInput = ""
    @State private var botStatus: StatusLine?
    @State private var isVerifying = false
    @State private var isChangingBot = false
    @State private var confirmRemove = false

    @State private var linkTask: Task<Void, Never>?
    @State private var chatStatus: StatusLine?
    @State private var showManualChat = false
    @State private var manualChatID = ""

    @State private var testStatus: StatusLine?
    @State private var isSending = false

    var body: some View {
        ScrollView {
            GlassEffectContainer(spacing: 14) {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    appearanceSection
                    sectionTitle("Telegram")
                    botStep
                    chatStep
                    testStep
                }
            }
            .padding(24)
            .padding(.top, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 500)
        .frame(minHeight: 560)
        .background(GlassBackdrop())
        .animation(.smooth, value: state.isBotConnected)
        .animation(.smooth, value: state.isConfigured)
        .animation(.smooth, value: linkTask == nil)
        .animation(.smooth, value: isChangingBot)
        .onDisappear { stopLinking() }
        .confirmationDialog("Remove your Telegram bot?", isPresented: $confirmRemove) {
            Button("Remove Bot", role: .destructive) { removeBot() }
        } message: {
            Text("Relay will delete the bot token from Keychain and forget your linked chat. The bot itself stays in Telegram; delete it with @BotFather if you no longer need it.")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text("Relay Settings").font(.title2.bold())
                Text("Relay messages you through your own private Telegram bot. Only you can talk to it, and it only sends to the chat you link here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 4)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 4)
            .padding(.leading, 4)
    }

    // MARK: Appearance

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Appearance")
            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Theme").font(.headline)
                    ThemePicker(selection: $state.theme)
                }
            }
        }
    }

    // MARK: Step 1 – Bot

    private var botStep: some View {
        StepCard(number: 1, title: isChangingBot ? "Change your bot" : "Create your bot", isDone: state.isBotConnected && !isChangingBot) {
            if state.isBotConnected && !isChangingBot {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.botName ?? "Your bot").font(.headline)
                        if let username = state.botUsername {
                            Text("@\(username)").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Change Bot") {
                        stopLinking()
                        botStatus = nil
                        isChangingBot = true
                    }
                    .buttonStyle(.glass)
                    Button("Remove Bot", role: .destructive) { confirmRemove = true }
                        .buttonStyle(.glass)
                        .tint(.red)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("In Telegram, open **@BotFather**, send **/newbot**, pick a name, and copy the token it gives you.")
                        .fixedSize(horizontal: false, vertical: true)
                    Link(destination: URL(string: "https://t.me/BotFather")!) {
                        Label("Open BotFather", systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(.glass)

                    HStack {
                        SecureField("Paste bot token", text: $tokenInput, prompt: Text("123456789:AA…"))
                            .textFieldStyle(.plain)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .glassEffect(.regular, in: .capsule)
                            .onSubmit { Task { await verifyBot() } }
                        if isChangingBot {
                            Button("Cancel") {
                                isChangingBot = false
                                tokenInput = ""
                                botStatus = nil
                            }
                            .buttonStyle(.glass)
                        }
                        Button(isVerifying ? "Checking…" : "Connect") { Task { await verifyBot() } }
                            .buttonStyle(.glassProminent)
                            .tint(Theme.accent)
                            .disabled(tokenInput.isEmpty || isVerifying)
                    }
                    if let botStatus { botStatus }
                    Text("The token is stored in your Mac's Keychain.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Step 2 – Chat

    private var chatStep: some View {
        StepCard(number: 2, title: "Link your chat", isDone: state.isConfigured, isEnabled: state.isBotConnected) {
            if state.isConfigured {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.chatName ?? "Linked chat").font(.headline)
                        Text("Chat ID \(state.chatID ?? "")").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Change") { state.setChat(id: nil, name: nil) }
                        .buttonStyle(.glass)
                }
            } else if linkTask != nil {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for you to press **Start** in Telegram…")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Cancel") { stopLinking() }
                        .buttonStyle(.glass)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Open your bot in Telegram and press **Start**. Relay will detect your chat automatically.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        startLinking()
                    } label: {
                        Label("Open \(state.botUsername.map { "@\($0)" } ?? "bot") in Telegram", systemImage: "paperplane.fill")
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.telegram)

                    if let chatStatus { chatStatus }

                    DisclosureGroup("Enter a chat ID manually", isExpanded: $showManualChat) {
                        HStack {
                            TextField("Chat ID", text: $manualChatID, prompt: Text("e.g. 123456789"))
                                .textFieldStyle(.plain)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .glassEffect(.regular, in: .capsule)
                            Button("Save") {
                                let id = manualChatID.trimmingCharacters(in: .whitespaces)
                                state.setChat(id: id, name: nil)
                            }
                            .buttonStyle(.glass)
                            .disabled(manualChatID.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        .padding(.top, 6)
                    }
                    .font(.callout)
                }
            }
        }
    }

    // MARK: Step 3 – Test

    private var testStep: some View {
        StepCard(number: 3, title: "Send a test", isDone: false, isEnabled: state.isConfigured) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Check that messages reach your phone.")
                    Spacer()
                    Button(isSending ? "Sending…" : "Send Test Message") { Task { await sendTest() } }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accent)
                        .disabled(isSending)
                }
                if let testStatus { testStatus }
            }
        }
    }

    // MARK: Actions

    private func verifyBot() async {
        isVerifying = true
        defer { isVerifying = false }
        do {
            try await state.connectBot(token: tokenInput)
            tokenInput = ""
            botStatus = nil
            isChangingBot = false
        } catch {
            botStatus = StatusLine(kind: .failure, text: error.localizedDescription)
        }
    }

    private func removeBot() {
        stopLinking()
        do {
            try state.disconnectBot()
            isChangingBot = false
            testStatus = nil
            chatStatus = nil
        } catch {
            botStatus = StatusLine(kind: .failure, text: error.localizedDescription)
        }
    }

    private func startLinking() {
        guard let username = state.botUsername,
              let url = URL(string: "https://t.me/\(username)?start=relay") else { return }
        chatStatus = nil
        linkTask = Task {
            do {
                try await state.linkChatFromNextMessage()
                chatStatus = nil
            } catch is CancellationError {
                // User cancelled.
            } catch let error as URLError where error.code == .cancelled {
                // Request cancelled with the task.
            } catch {
                chatStatus = StatusLine(kind: .failure, text: error.localizedDescription)
            }
            linkTask = nil
        }
        NSWorkspace.shared.open(url)
    }

    private func stopLinking() {
        linkTask?.cancel()
        linkTask = nil
    }

    private func sendTest() async {
        isSending = true
        defer { isSending = false }
        do {
            try await state.sendTestMessage()
            testStatus = StatusLine(kind: .success, text: "Sent. Check Telegram on your phone.")
        } catch {
            testStatus = StatusLine(kind: .failure, text: error.localizedDescription)
        }
    }
}

/// A numbered glass card for one setup step.
private struct StepCard<Content: View>: View {
    let number: Int
    let title: String
    var isDone: Bool
    var isEnabled: Bool = true
    @ViewBuilder var content: Content

    var body: some View {
        GlassCard(tint: isDone ? Color.green.opacity(0.18) : nil) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(isDone ? Color.green : Theme.accent)
                        if isDone {
                            Image(systemName: "checkmark").font(.caption.bold())
                        } else {
                            Text("\(number)").font(.caption.bold())
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    Text(title).font(.headline)
                }
                content
            }
        }
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
    }
}
