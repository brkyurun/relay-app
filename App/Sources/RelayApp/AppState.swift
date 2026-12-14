import Foundation
import SwiftUI

/// App-wide state shared by the menu and the settings window.
@MainActor
final class AppState: ObservableObject {
    private enum Keys {
        static let isEnabled = "isEnabled"
        static let chatID = "telegramChatID"
    }

    /// When false, the app must not read or queue notifications.
    /// Capture code should check this (or observe `$isEnabled`) before doing any work.
    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Keys.isEnabled) }
    }

    @Published var chatID: String {
        didSet { UserDefaults.standard.set(chatID, forKey: Keys.chatID) }
    }

    @Published private(set) var hasBotToken: Bool

    private let keychain = KeychainStore(service: "com.brkyurun.relay", account: "telegram-bot-token")

    init() {
        let defaults = UserDefaults.standard
        isEnabled = defaults.bool(forKey: Keys.isEnabled)
        chatID = defaults.string(forKey: Keys.chatID) ?? ""
        hasBotToken = (try? keychain.read())?.isEmpty == false
    }

    var isConfigured: Bool { hasBotToken && !chatID.trimmingCharacters(in: .whitespaces).isEmpty }

    func saveBotToken(_ token: String) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try keychain.delete()
        } else {
            try keychain.save(trimmed)
        }
        hasBotToken = !trimmed.isEmpty
    }

    func botToken() throws -> String? {
        try keychain.read()
    }

    func telegramClient() throws -> TelegramClient {
        guard let token = try botToken(), !token.isEmpty else {
            throw TelegramError.notConfigured("Add a bot token in Settings.")
        }
        return TelegramClient(token: token)
    }

    /// Sends a message to the configured chat.
    func send(_ text: String) async throws {
        let chat = chatID.trimmingCharacters(in: .whitespaces)
        guard !chat.isEmpty else { throw TelegramError.notConfigured("Add a chat ID in Settings.") }
        try await telegramClient().sendMessage(chatID: chat, text: text)
    }

    func sendTestMessage() async throws {
        let host = Host.current().localizedName ?? "your Mac"
        try await send("✅ Relay test message from \(host).")
    }
}
