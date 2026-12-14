import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var state: AppState

    @State private var tokenInput = ""
    @State private var chatInput = ""
    @State private var status: Status?
    @State private var isBusy = false
    @State private var foundChats: [TelegramClient.Chat] = []

    private enum Status {
        case success(String)
        case failure(String)
    }

    var body: some View {
        Form {
            Section {
                SecureField("Bot token", text: $tokenInput, prompt: Text(state.hasBotToken ? "Saved in Keychain" : "123456:ABC-DEF…"))
                Text("Create a bot with @BotFather in Telegram and paste its token here. It is stored in your login Keychain.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Telegram bot")
            }

            Section {
                HStack {
                    TextField("Chat ID", text: $chatInput, prompt: Text("e.g. 123456789"))
                    Button("Find…") { Task { await findChats() } }
                        .disabled(isBusy || (!state.hasBotToken && tokenInput.isEmpty))
                }
                Text("Send any message to your bot first, then press Find to pick your chat.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(foundChats, id: \.id) { chat in
                    Button("\(chat.displayName) (\(chat.type)) – \(String(chat.id))") {
                        chatInput = String(chat.id)
                        foundChats = []
                    }
                    .buttonStyle(.link)
                }
            } header: {
                Text("Chat")
            }

            HStack {
                if let status {
                    switch status {
                    case .success(let message): Label(message, systemImage: "checkmark.circle").foregroundStyle(.green)
                    case .failure(let message): Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
                Spacer()
                if state.hasBotToken {
                    Button("Remove Token", role: .destructive) { removeToken() }
                }
                Button("Save") { save() }
                Button("Save & Send Test") { Task { await saveAndTest() } }
                    .keyboardShortcut(.defaultAction)
            }
            .disabled(isBusy)
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .padding()
        .onAppear { chatInput = state.chatID }
    }

    @discardableResult
    private func save() -> Bool {
        do {
            if !tokenInput.isEmpty {
                try state.saveBotToken(tokenInput)
                tokenInput = ""
            }
            state.chatID = chatInput.trimmingCharacters(in: .whitespaces)
            status = .success("Saved")
            return true
        } catch {
            status = .failure(error.localizedDescription)
            return false
        }
    }

    private func removeToken() {
        do {
            try state.saveBotToken("")
            status = .success("Token removed")
        } catch {
            status = .failure(error.localizedDescription)
        }
    }

    private func saveAndTest() async {
        guard save() else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await state.sendTestMessage()
            status = .success("Test message sent")
        } catch {
            status = .failure(error.localizedDescription)
        }
    }

    private func findChats() async {
        isBusy = true
        defer { isBusy = false }
        do {
            let client: TelegramClient
            if !tokenInput.isEmpty {
                client = TelegramClient(token: tokenInput.trimmingCharacters(in: .whitespacesAndNewlines))
            } else {
                client = try state.telegramClient()
            }
            foundChats = try await client.recentChats()
            status = foundChats.isEmpty
                ? .failure("No messages found. Send your bot a message and try again.")
                : nil
        } catch {
            status = .failure(error.localizedDescription)
        }
    }
}
