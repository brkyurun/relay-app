import SwiftUI

/// The Telegram part of Settings: guided setup (connect a bot, link your
/// chat, send a test) plus Change Bot and Remove Bot.
struct TelegramSettings: View {
    @EnvironmentObject private var state: AppState

    @State private var tokenInput = ""
    @State private var botStatus: StatusLine?
    @State private var isVerifying = false
    @State private var isChangingBot = false
    @State private var showToken = false
    @State private var confirmRemove = false

    @State private var linkTask: Task<Void, Never>?
    @State private var chatStatus: StatusLine?
    @State private var showManualChat = false
    @State private var manualChatID = ""

    @State private var testStatus: StatusLine?
    @State private var isSending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            botStep
            chatStep
            testStep
            if !state.outbox.isEmpty {
                StatusLine(kind: .info, text: "\(state.outbox.count) alert\(state.outbox.count == 1 ? "" : "s") waiting. They'll be sent once your bot and chat are connected.")
            }
        }
        .animation(.smooth, value: state.isBotConnected)
        .animation(.smooth, value: state.isConfigured)
        .animation(.smooth, value: linkTask == nil)
        .animation(.smooth, value: isChangingBot)
        .onDisappear { stopLinking() }
        .confirmationDialog("Remove your Telegram bot?", isPresented: $confirmRemove) {
            Button("Remove Bot", role: .destructive) { Task { await removeBot() } }
        } message: {
            Text("Relay will say goodbye in your chat, delete the bot token from Keychain, forget your chat and turn relaying off. Queued alerts are kept until you connect a bot again. The bot itself stays in Telegram; delete it with @BotFather if you no longer need it.")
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
                if let botStatus { botStatus }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("In Telegram, open **@BotFather**, send **/newbot**, pick a name, and copy the token it gives you.")
                        .fixedSize(horizontal: false, vertical: true)
                    Link(destination: URL(string: "https://t.me/BotFather")!) {
                        Label("Open BotFather", systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(.glass)

                    HStack {
                        HStack(spacing: 6) {
                            Group {
                                if showToken {
                                    TextField("Paste bot token", text: $tokenInput, prompt: Text("123456789:AA…"))
                                } else {
                                    SecureField("Paste bot token", text: $tokenInput, prompt: Text("123456789:AA…"))
                                }
                            }
                            .textFieldStyle(.plain)
                            .font(showToken ? .body.monospaced() : .body)
                            Button {
                                showToken.toggle()
                            } label: {
                                Image(systemName: showToken ? "eye.slash" : "eye")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help(showToken ? "Hide token" : "Show token")
                            .accessibilityLabel(showToken ? "Hide token" : "Show token")
                        }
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
        let changing = isChangingBot
        let oldBot = state.botUsername
        do {
            let result = try await state.connectBot(token: tokenInput)
            tokenInput = ""
            isChangingBot = false
            switch result {
            case .ready:
                botStatus = changing ? StatusLine(kind: .success, text: "Switched to @\(state.botUsername ?? "your new bot").") : nil
            case .needsStart:
                botStatus = StatusLine(kind: .info, text: "Switched bots. Press Start with @\(state.botUsername ?? "the new bot") in Telegram so it can message you.")
                if let username = state.botUsername, let url = URL(string: "https://t.me/\(username)?start=relay") {
                    NSWorkspace.shared.open(url)
                }
            }
        } catch {
            if changing, let oldBot {
                botStatus = StatusLine(kind: .failure, text: "Couldn't connect the new bot: \(error.localizedDescription) Your current bot @\(oldBot) is still connected and working.")
            } else {
                botStatus = StatusLine(kind: .failure, text: error.localizedDescription)
            }
        }
    }

    private func removeBot() async {
        stopLinking()
        do {
            try await state.removeBot()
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
