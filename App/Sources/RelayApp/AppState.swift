import Foundation
import SwiftUI

/// App-wide state shared by the menu bar panel and the setup window.
@MainActor
final class AppState: ObservableObject {
    private enum Keys {
        static let isEnabled = "isEnabled"
        static let chatID = "telegramChatID"
        static let chatName = "telegramChatName"
        static let botUsername = "telegramBotUsername"
        static let botName = "telegramBotName"
        static let theme = "theme"
    }

    private let defaults = UserDefaults.standard
    private let keychain = KeychainStore(service: "com.brkyurun.relay", account: "telegram-bot-token")

    /// When false, the app must not read or queue notifications.
    /// Capture code should check this (or observe `$isEnabled`) before doing any work.
    @Published var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.isEnabled) }
    }

    /// Light, dark or follow the system. Applied app-wide through NSApp.appearance.
    @Published var theme: AppTheme {
        didSet {
            defaults.set(theme.rawValue, forKey: Keys.theme)
            theme.apply()
        }
    }

    @Published private(set) var hasBotToken: Bool
    @Published private(set) var botUsername: String?
    @Published private(set) var botName: String?
    @Published private(set) var chatID: String?
    @Published private(set) var chatName: String?

    init() {
        isEnabled = defaults.bool(forKey: Keys.isEnabled)
        chatID = defaults.string(forKey: Keys.chatID)
        chatName = defaults.string(forKey: Keys.chatName)
        botUsername = defaults.string(forKey: Keys.botUsername)
        botName = defaults.string(forKey: Keys.botName)
        hasBotToken = (try? keychain.read())?.isEmpty == false
        theme = AppTheme(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .system
        theme.apply()
    }

    var isBotConnected: Bool { hasBotToken && botUsername != nil }
    var isConfigured: Bool { hasBotToken && !(chatID ?? "").isEmpty }

    // MARK: Bot

    /// Checks the token with Telegram (getMe) and saves it to the Keychain if it works.
    func connectBot(token raw: String) async throws {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw TelegramError.notConfigured("Paste your bot token first.") }
        let bot = try await TelegramClient(token: token).getMe()
        try keychain.save(token)
        hasBotToken = true
        // A different bot can't message the old chat until you press Start with it.
        if bot.username != botUsername { setChat(id: nil, name: nil) }
        setBot(username: bot.username, name: bot.first_name)
    }

    func disconnectBot() throws {
        try keychain.delete()
        hasBotToken = false
        setBot(username: nil, name: nil)
        setChat(id: nil, name: nil)
    }

    private func setBot(username: String?, name: String?) {
        botUsername = username
        botName = name
        defaults.set(username, forKey: Keys.botUsername)
        defaults.set(name, forKey: Keys.botName)
    }

    func telegramClient() throws -> TelegramClient {
        guard let token = try keychain.read(), !token.isEmpty else {
            throw TelegramError.notConfigured("Connect your bot first.")
        }
        return TelegramClient(token: token)
    }

    // MARK: Chat

    func setChat(id: String?, name: String?) {
        chatID = id
        chatName = name
        defaults.set(id, forKey: Keys.chatID)
        defaults.set(name, forKey: Keys.chatName)
    }

    /// Waits until someone presses Start (or sends any message) in a private chat
    /// with the bot, then saves that chat and sends a confirmation.
    func linkChatFromNextMessage() async throws {
        let chat = try await telegramClient().waitForNextPrivateChat()
        setChat(id: String(chat.id), name: chat.displayName)
        try await send("✅ Relay is connected. Outlook and Teams alerts from your Mac will arrive here.")
    }

    // MARK: Sending

    /// Sends a message to the configured chat.
    func send(_ text: String) async throws {
        guard let chat = chatID, !chat.isEmpty else {
            throw TelegramError.notConfigured("Link your Telegram chat first.")
        }
        try await telegramClient().sendMessage(chatID: chat, text: text)
    }

    func sendTestMessage() async throws {
        let host = Host.current().localizedName ?? "your Mac"
        try await send("👋 Test message from Relay on \(host).")
    }
}
