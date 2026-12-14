import Foundation
import ServiceManagement
import SwiftUI

/// An app whose notifications Relay forwards.
struct WatchedApp: Codable, Identifiable, Hashable {
    var bundleID: String
    var name: String
    var isEnabled: Bool = true

    var id: String { bundleID }

    static let defaults: [WatchedApp] = [
        WatchedApp(bundleID: "com.microsoft.Outlook", name: "Microsoft Outlook"),
        WatchedApp(bundleID: "com.microsoft.teams2", name: "Microsoft Teams"),
    ]
}

/// App-wide state shared by the menu bar panel and the settings window.
@MainActor
final class AppState: ObservableObject {
    private enum Keys {
        static let isEnabled = "isEnabled"
        static let chatID = "telegramChatID"
        static let chatName = "telegramChatName"
        static let botUsername = "telegramBotUsername"
        static let botName = "telegramBotName"
        static let theme = "theme"
        static let batchDelay = "batchDelaySeconds"
        static let watchedApps = "watchedApps"
        static let activeHoursEnabled = "activeHoursEnabled"
        static let activeStart = "activeHoursStartMinutes"
        static let activeEnd = "activeHoursEndMinutes"
        static let outbox = "outbox"
    }

    static let batchDelayRange = 10...300

    private let defaults = UserDefaults.standard
    private let keychain = KeychainStore(service: "com.brkyurun.relay", account: "telegram-bot-token")

    // MARK: Published settings

    /// Master switch. When false, the app must not read or queue notifications.
    /// Capture code should use `shouldRelay()` rather than this alone, so active hours apply.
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

    /// Seconds to wait after a notification so follow-ups are sent as one batch.
    @Published var batchDelay: Int {
        didSet { defaults.set(batchDelay, forKey: Keys.batchDelay) }
    }

    @Published var watchedApps: [WatchedApp] {
        didSet { defaults.set(try? JSONEncoder().encode(watchedApps), forKey: Keys.watchedApps) }
    }

    /// When on, Relay only works between `activeStart` and `activeEnd` (minutes after midnight).
    /// A window that ends before it starts runs overnight.
    @Published var activeHoursEnabled: Bool {
        didSet { defaults.set(activeHoursEnabled, forKey: Keys.activeHoursEnabled) }
    }
    @Published var activeStart: Int {
        didSet { defaults.set(activeStart, forKey: Keys.activeStart) }
    }
    @Published var activeEnd: Int {
        didSet { defaults.set(activeEnd, forKey: Keys.activeEnd) }
    }

    @Published private(set) var hasBotToken: Bool
    @Published private(set) var botUsername: String?
    @Published private(set) var botName: String?
    @Published private(set) var chatID: String?
    @Published private(set) var chatName: String?

    /// Alerts that couldn't be sent yet (no bot, or Telegram unreachable).
    /// They are kept across restarts and sent once a bot is connected again.
    @Published private(set) var outbox: [String] {
        didSet { defaults.set(outbox, forKey: Keys.outbox) }
    }

    init() {
        isEnabled = defaults.bool(forKey: Keys.isEnabled)
        chatID = defaults.string(forKey: Keys.chatID)
        chatName = defaults.string(forKey: Keys.chatName)
        botUsername = defaults.string(forKey: Keys.botUsername)
        botName = defaults.string(forKey: Keys.botName)
        hasBotToken = (try? keychain.read())?.isEmpty == false
        theme = AppTheme(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .system
        let storedDelay = defaults.integer(forKey: Keys.batchDelay)
        batchDelay = storedDelay == 0 ? 30 : storedDelay
        if let data = defaults.data(forKey: Keys.watchedApps),
           let apps = try? JSONDecoder().decode([WatchedApp].self, from: data) {
            watchedApps = apps
        } else {
            watchedApps = WatchedApp.defaults
        }
        activeHoursEnabled = defaults.bool(forKey: Keys.activeHoursEnabled)
        activeStart = defaults.object(forKey: Keys.activeStart) as? Int ?? 9 * 60
        activeEnd = defaults.object(forKey: Keys.activeEnd) as? Int ?? 18 * 60
        outbox = defaults.stringArray(forKey: Keys.outbox) ?? []
        theme.apply()
    }

    var isBotConnected: Bool { hasBotToken && botUsername != nil }
    var isConfigured: Bool { hasBotToken && !(chatID ?? "").isEmpty }

    // MARK: Relay rules

    func isWithinActiveHours(_ date: Date = .now) -> Bool {
        guard activeHoursEnabled, activeStart != activeEnd else { return true }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        let now = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if activeStart < activeEnd {
            return now >= activeStart && now < activeEnd
        }
        return now >= activeStart || now < activeEnd // overnight
    }

    /// Whether a notification from `bundleID` should be read and queued right now.
    func shouldRelay(bundleID: String, at date: Date = .now) -> Bool {
        isEnabled && isWithinActiveHours(date)
            && watchedApps.contains { $0.bundleID == bundleID && $0.isEnabled }
    }

    // MARK: Watched apps

    /// Adds an app from its .app bundle. Returns false if it has no bundle ID.
    @discardableResult
    func addWatchedApp(at url: URL) -> Bool {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return false }
        if let index = watchedApps.firstIndex(where: { $0.bundleID == id }) {
            watchedApps[index].isEnabled = true
            return true
        }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? FileManager.default.displayName(atPath: url.path)
        watchedApps.append(WatchedApp(bundleID: id, name: name))
        return true
    }

    func removeWatchedApp(_ app: WatchedApp) {
        watchedApps.removeAll { $0.bundleID == app.bundleID }
    }

    // MARK: Launch at login

    var launchAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setLaunchAtLogin(_ on: Bool) throws {
        defer { objectWillChange.send() }
        if on {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    // MARK: Bot

    enum BotChangeResult {
        /// The bot can message your chat (or no chat is linked yet).
        case ready
        /// The new bot is saved but you need to press Start with it first.
        case needsStart
    }

    /// Checks the token with Telegram (getMe) and only then saves it to the Keychain.
    /// If the check fails, the previous token stays in place and keeps working.
    /// Your linked chat is kept: a private chat's ID is your user ID, which is the same for every bot.
    @discardableResult
    func connectBot(token raw: String) async throws -> BotChangeResult {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw TelegramError.notConfigured("Paste your bot token first.") }
        let previousUsername = botUsername
        let bot = try await TelegramClient(token: token).getMe()
        try keychain.save(token)
        hasBotToken = true
        setBot(username: bot.username, name: bot.first_name)

        guard isConfigured else { return .ready }
        do {
            if previousUsername != nil, previousUsername != bot.username {
                try await send("🔁 Relay now sends alerts through this bot.")
            }
            await flushOutbox()
            return .ready
        } catch TelegramError.api(code: 403?, _) {
            return .needsStart
        }
    }

    /// Says goodbye in the chat (best effort), deletes the token, forgets the chat and turns relaying off.
    /// Queued alerts are kept and sent once a bot is connected again.
    func removeBot() async throws {
        if isConfigured {
            try? await send("👋 Relay has been disconnected. You won't get alerts here until you set it up again.")
        }
        try keychain.delete()
        hasBotToken = false
        setBot(username: nil, name: nil)
        setChat(id: nil, name: nil)
        isEnabled = false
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
    /// with the bot, then saves that chat, sends a confirmation and any queued alerts.
    func linkChatFromNextMessage() async throws {
        let chat = try await telegramClient().waitForNextPrivateChat()
        setChat(id: String(chat.id), name: chat.displayName)
        try await send("✅ Relay is connected. Outlook and Teams alerts from your Mac will arrive here.")
        await flushOutbox()
    }

    // MARK: Sending

    /// Sends a message to the configured chat.
    func send(_ text: String) async throws {
        guard let chat = chatID, !chat.isEmpty else {
            throw TelegramError.notConfigured("Link your Telegram chat first.")
        }
        try await telegramClient().sendMessage(chatID: chat, text: text)
    }

    /// Entry point for captured alerts: sends now, or queues if that isn't possible.
    func relay(_ text: String) async {
        guard isConfigured, outbox.isEmpty else {
            outbox.append(text)
            if isConfigured { await flushOutbox() }
            return
        }
        do {
            try await send(text)
        } catch {
            outbox.append(text)
        }
    }

    /// Sends queued alerts in order, stopping at the first failure.
    func flushOutbox() async {
        while isConfigured, let next = outbox.first {
            do {
                try await send(next)
                outbox.removeFirst()
            } catch {
                return
            }
        }
    }

    func sendTestMessage() async throws {
        let host = Host.current().localizedName ?? "your Mac"
        try await send("👋 Test message from Relay on \(host).")
    }
}
