import Foundation
import OSLog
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
        static let chatName = "telegramChatName"
        static let isPaired = "telegramPaired"
        static let theme = "theme"
        static let batchDelay = "batchDelaySeconds"
        static let watchedApps = "watchedApps"
        static let activeHoursEnabled = "activeHoursEnabled"
        static let includePreviews = "includeMessagePreviews"
        static let outboxNeedsConfirmation = "outboxNeedsConfirmation"
        static let tokenRotatedAt = "deviceTokenRotatedAt"
        static let activeStart = "activeHoursStartMinutes"
        static let activeEnd = "activeHoursEndMinutes"
        /// Plain-text outbox from earlier builds; migrated into `OutboxStore` and removed.
        static let legacyOutbox = "outbox"
    }

    static let batchDelayRange = 10...300

    private let defaults = UserDefaults.standard
    /// This Mac's device token for the Relay server.
    private let keychain = KeychainStore(service: "com.brkyurun.relay", account: "relay-device-token")
    private let outboxStore = OutboxStore()

    // MARK: Published settings

    /// Master switch. When false, the app must not read or queue notifications.
    /// Capture code should use `shouldRelay()` rather than this alone, so active hours apply.
    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Keys.isEnabled)
            updateCapture()
        }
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

    /// Whether alerts include the message text. Off by default: Telegram bot chats are
    /// not end-to-end encrypted, so previews would be readable on Telegram's servers.
    /// When off, alerts name only the app and the sender.
    @Published var includePreviews: Bool {
        didSet { defaults.set(includePreviews, forKey: Keys.includePreviews) }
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

    /// Whether the Relay server says this Mac is paired with a Telegram chat.
    @Published private(set) var isPaired: Bool {
        didSet { defaults.set(isPaired, forKey: Keys.isPaired) }
    }
    @Published private(set) var chatName: String? {
        didSet { defaults.set(chatName, forKey: Keys.chatName) }
    }

    /// Alerts that couldn't be sent yet (not connected, or Telegram unreachable).
    /// Kept encrypted across restarts, capped and expired by `OutboxStore`, and sent
    /// once Telegram is connected again.
    @Published private(set) var outbox: [QueuedAlert] {
        didSet { outboxStore.save(outbox) }
    }

    /// Set when Telegram gets connected while alerts are queued. Those alerts are held
    /// until the user confirms the connected chat is theirs, so a link that someone
    /// else opened never receives them.
    @Published private(set) var outboxNeedsConfirmation: Bool {
        didSet { defaults.set(outboxNeedsConfirmation, forKey: Keys.outboxNeedsConfirmation) }
    }

    init() {
        isEnabled = defaults.bool(forKey: Keys.isEnabled)
        chatName = defaults.string(forKey: Keys.chatName)
        isPaired = defaults.bool(forKey: Keys.isPaired) && (try? keychain.read())?.isEmpty == false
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
        includePreviews = defaults.bool(forKey: Keys.includePreviews)
        activeStart = defaults.object(forKey: Keys.activeStart) as? Int ?? 9 * 60
        activeEnd = defaults.object(forKey: Keys.activeEnd) as? Int ?? 18 * 60
        outbox = outboxStore.load()
        outboxNeedsConfirmation = defaults.bool(forKey: Keys.outboxNeedsConfirmation)
        theme.apply()
        Self.removeLegacyBotToken()
        migrateLegacyOutbox()
        setUpCapture()
    }

    // MARK: Notification capture

    private let capture = NotificationCapture()
    private let batcher = AlertBatcher()
    private var permissionTimer: Timer?

    /// Whether Relay may read notification banners (Privacy & Security › Accessibility).
    @Published private(set) var hasAccessibility = NotificationCapture.hasPermission
    /// Alerts caught and waiting for the batch interval to pass.
    @Published private(set) var batchedCount = 0
    /// The last few banners seen while on, newest first, to check what Relay picks up.
    @Published private(set) var recentBanners: [RecentBanner] = []

    struct RecentBanner: Identifiable {
        let id = UUID()
        let date: Date
        let appName: String?   // nil when it isn't from a watched app
        let relayed: Bool
        let sender: String?
    }

    private func setUpCapture() {
        capture.onBanner = { [weak self] banner in self?.handle(banner) }
        batcher.delay = { [weak self] in TimeInterval(self?.batchDelay ?? 30) }
        batcher.cap = { [weak self] in max(120, TimeInterval(self?.batchDelay ?? 30) * 2) }
        batcher.send = { [weak self] alerts in
            guard let self else { return }
            batchedCount = 0
            await relay(alerts)
        }
        updateCapture()
    }

    /// Reads banners only while relaying is on and Accessibility is allowed.
    private func updateCapture() {
        hasAccessibility = NotificationCapture.hasPermission
        Self.log.notice("Capture: relaying \(self.isEnabled, privacy: .public), accessibility \(self.hasAccessibility, privacy: .public)")
        if isEnabled && hasAccessibility {
            capture.start()
        } else {
            capture.stop()
        }
        if !isEnabled {
            batcher.discard()
            batchedCount = 0
        }
        watchPermissionIfNeeded()
    }

    /// While relaying is on without Accessibility, check every 2 seconds so capture
    /// starts as soon as the user allows it in System Settings.
    private func watchPermissionIfNeeded() {
        let waiting = isEnabled && !hasAccessibility
        if waiting, permissionTimer == nil {
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, NotificationCapture.hasPermission else { return }
                    self.updateCapture()
                }
            }
        } else if !waiting {
            permissionTimer?.invalidate()
            permissionTimer = nil
        }
    }

    func requestAccessibility() {
        NotificationCapture.requestPermission()
        updateCapture()
    }

    /// Alerts relayed in the last 10 minutes, keyed by app, sender and text.
    private var recentAlertKeys: [String: Date] = [:]
    /// True while `flushOutbox` is sending, so two flushes can't send the same item.
    private var isFlushing = false

    private func handle(_ banner: Banner) {
        let app = BannerParser.app(for: banner, in: watchedApps)
        if app == nil {
            // The label is usually an app name, but for a banner without a description it's
            // the banner's first line, which can be another app's message text. Keep it
            // private: macOS redacts it unless a profile on this Mac unlocks private data.
            Self.log.notice("Banner not relayed (has description: \(!banner.summary.isEmpty, privacy: .public)), app label: \(BannerParser.appLabel(of: banner), privacy: .private)")
        }
        let alert = app.map { BannerParser.alert(from: banner, app: $0) }
        let relayed = app.map { shouldRelay(bundleID: $0.bundleID) } ?? false
        recentBanners.insert(
            RecentBanner(date: .now, appName: app?.name, relayed: relayed, sender: alert?.sender),
            at: 0
        )
        if recentBanners.count > 10 { recentBanners.removeLast(recentBanners.count - 10) }
        guard relayed, let alert else { return }
        // The same notification is often read more than once: its time label changes
        // ("now" → "1m"), it moves into a stack, or it's shown again. Relay each one once.
        let key = [alert.appName, alert.sender ?? "", alert.preview ?? ""].joined(separator: "\u{1F}")
        let now = Date.now
        recentAlertKeys = recentAlertKeys.filter { now.timeIntervalSince($0.value) < 600 }
        guard recentAlertKeys[key] == nil else { return }
        recentAlertKeys[key] = now
        batcher.add(alert)
        batchedCount = batcher.count
    }

    /// Earlier builds kept the outbox in plain text in UserDefaults: move it into the
    /// encrypted store, then delete the plain-text copy.
    private func migrateLegacyOutbox() {
        guard let legacy = defaults.stringArray(forKey: Keys.legacyOutbox) else { return }
        outbox = OutboxStore.pruned(outbox + legacy.map { QueuedAlert(text: $0, queuedAt: .now) })
        outboxStore.save(outbox) // didSet doesn't run inside init.
        defaults.removeObject(forKey: Keys.legacyOutbox)
    }

    /// Whether alerts can be sent: this Mac is paired with a Telegram chat.
    var isConfigured: Bool { isPaired }

    /// Earlier builds stored a personal bot token; the shared Relay bot replaces it.
    private static func removeLegacyBotToken() {
        try? KeychainStore(service: "com.brkyurun.relay", account: "telegram-bot-token").delete()
        for key in ["telegramChatID", "telegramBotUsername", "telegramBotName"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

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

    // MARK: Telegram pairing

    private func client() throws -> RelayClient {
        guard let url = RelayClient.configuredURL else { throw RelayError.misconfigured }
        return RelayClient(baseURL: url, token: try keychain.read())
    }

    /// Starts pairing: registers this Mac with the Relay server if needed and
    /// returns the Telegram link that pairs it once the user presses Start.
    func beginPairing() async throws -> RelayClient.Pairing {
        // Whatever this Mac was paired with before, the chat this pairing ends with counts
        // as new: forget the saved state, so refreshStatus holds queued alerts until the
        // user confirms the chat. Otherwise a saved "paired" left over from a launch where
        // the Keychain read failed would send them straight to whoever opened the link.
        defaults.set(false, forKey: Keys.isPaired)
        var client = try client()
        if client.token != nil {
            do {
                return try await client.newPairing()
            } catch let error as RelayError where error.status == 401 {
                forgetToken(ifStill: client.token) // The server forgot this device: register again.
                client.token = nil
            }
        }
        let pairing = try await client.createDevice()
        guard let token = pairing.token else { throw RelayError.invalidResponse }
        try keychain.save(token)
        defaults.set(Date.now, forKey: Keys.tokenRotatedAt)
        return pairing
    }

    /// Deletes the stored device token after the server refused `token`, unless the Keychain
    /// already holds a different one. A rotation can save a new token while an older request
    /// is still in flight; that request's 401 must not delete the new token.
    private func forgetToken(ifStill token: String?) {
        guard let token, (try? keychain.read()) == token else { return }
        try? keychain.delete()
    }

    /// Polls the server until the chat is paired or the code expires.
    /// Returns true once paired; cancel the surrounding Task to stop.
    func waitForPairing(until expiresAt: TimeInterval) async throws -> Bool {
        while Date().timeIntervalSince1970 < expiresAt {
            try await Task.sleep(for: .seconds(2))
            if try await refreshStatus() { return true }
        }
        return false
    }

    /// How often the device token is replaced.
    static let tokenRotationInterval: TimeInterval = 30 * 24 * 60 * 60

    /// Replaces the device token if it's older than `tokenRotationInterval`. The new token
    /// is saved before it's ever used, and the server keeps the old one valid until then,
    /// so a failure at any step leaves a working token.
    private func rotateTokenIfDue(_ client: RelayClient) async {
        let last = defaults.object(forKey: Keys.tokenRotatedAt) as? Date
        guard let last else {
            defaults.set(Date.now, forKey: Keys.tokenRotatedAt) // Start the clock on first run.
            return
        }
        guard Date.now.timeIntervalSince(last) > Self.tokenRotationInterval,
              let token = try? await client.rotateToken(),
              (try? keychain.save(token)) != nil
        else { return }
        defaults.set(Date.now, forKey: Keys.tokenRotatedAt)
    }

    /// Asks the server whether this Mac is paired; flushes queued alerts once it is.
    @discardableResult
    func refreshStatus() async throws -> Bool {
        let client = try client()
        guard client.token != nil else {
            isPaired = false
            return false
        }
        do {
            let status = try await client.status()
            await rotateTokenIfDue(client)
            // Compare with the last state the server confirmed (saved by isPaired's didSet), not
            // the in-memory flag: that one is false after a launch where the Keychain read
            // failed (e.g. while macOS asked for access), which made a still-paired Mac look
            // newly paired and held its queued alerts for confirmation.
            let wasPaired = defaults.bool(forKey: Keys.isPaired)
            isPaired = status.paired
            chatName = status.chatName
            if isPaired && !wasPaired && !outbox.isEmpty { outboxNeedsConfirmation = true }
            // Send anything queued while the pairing state was unknown.
            if isPaired && !outboxNeedsConfirmation && !outbox.isEmpty { await flushOutbox() }
            return isPaired
        } catch let error as RelayError where error.status == 401 {
            forgetToken(ifStill: client.token)
            isPaired = false
            chatName = nil
            return false
        }
    }

    /// Says goodbye in the chat, unregisters this Mac and turns relaying off.
    /// Queued alerts are kept and sent once Telegram is connected again, unless
    /// `discardQueued` is set.
    func disconnect(discardQueued: Bool = false) async throws {
        if let client = try? client(), client.token != nil {
            do {
                try await client.deleteDevice()
            } catch let error as RelayError where error.status == 401 {
                // Already gone on the server.
            }
        }
        try keychain.delete()
        isPaired = false
        chatName = nil
        isEnabled = false
        if discardQueued { discardOutbox() }
    }

    /// Deletes every queued alert along with the key that encrypted them.
    func discardOutbox() {
        outbox = []
        outboxNeedsConfirmation = false
        outboxStore.clear()
    }

    // MARK: Sending

    /// Sends a message to the paired chat through the Relay server.
    func send(_ text: String) async throws {
        guard isPaired else { throw RelayError.notConnected }
        var usedToken: String?
        do {
            // Run the request in its own task so it always finishes. Callers run inside tasks
            // that get cancelled (a closed menu panel's .task, the batcher's timer when a new
            // alert arrives); a cancelled request could still reach Telegram while Relay
            // counted it as failed and sent it again later.
            let client = try client()
            usedToken = client.token
            try await Task { try await client.send(text) }.value
        } catch let error as RelayError where error.status == 410 || error.status == 409 || error.status == 401 {
            // Unpaired on the server side (e.g. /stop in Telegram, or the bot was blocked).
            if error.status == 401 { forgetToken(ifStill: usedToken) }
            isPaired = false
            chatName = nil
            throw error
        }
    }

    /// Entry point for notification capture: formats a batch of alerts as one message,
    /// leaving out message text unless previews are on, then relays it.
    func relay(_ alerts: [CapturedAlert]) async {
        guard !alerts.isEmpty else { return }
        await relay(CapturedAlert.message(for: alerts, includePreviews: includePreviews))
    }

    /// Sends a formatted message now, or queues it if that isn't possible.
    private static let log = Logger(subsystem: "com.brkyurun.relay", category: "send")

    /// An error for the log without its details: a URLError's description includes the
    /// server address, and other errors could carry text from the request.
    static func logSummary(_ error: Error) -> String {
        switch error {
        case let error as RelayError:
            if case .server(let status, let code, _) = error { return "server \(status) \(code)" }
            return "relay \(error)"
        case let error as URLError:
            return "network \(error.code.rawValue)"
        default:
            let ns = error as NSError
            return "\(ns.domain) \(ns.code)"
        }
    }

    func relay(_ text: String) async {
        // The launch-time pairing check can fail (Keychain prompt, no network): ask the
        // server again before queueing.
        if !isConfigured { _ = try? await refreshStatus() }
        guard isConfigured, outbox.isEmpty, !isFlushing else {
            Self.log.notice("Queued (paired: \(self.isConfigured, privacy: .public), already queued: \(self.outbox.count, privacy: .public))")
            enqueue(text)
            if isConfigured { await flushOutbox() }
            return
        }
        do {
            try await send(text)
        } catch {
            Self.log.error("Send failed, queued: \(Self.logSummary(error), privacy: .public)")
            enqueue(text)
        }
    }

    private func enqueue(_ text: String) {
        outbox = OutboxStore.pruned(outbox + [QueuedAlert(text: text, queuedAt: .now)])
    }

    /// The user checked the connected chat: send what was queued before connecting.
    func confirmOutbox() async {
        outboxNeedsConfirmation = false
        await flushOutbox()
    }

    /// Sends queued alerts in order, stopping at the first failure. Does nothing while
    /// queued alerts wait for the user to confirm a newly connected chat.
    func flushOutbox() async {
        guard !isFlushing else { return }
        isFlushing = true
        defer { isFlushing = false }
        // Drop alerts queued by an earlier build that relayed Relay's own Telegram messages.
        outbox = OutboxStore.pruned(outbox).filter { !BannerParser.isRelayEcho($0.text) }
        if outbox.isEmpty { outboxNeedsConfirmation = false }
        guard !outboxNeedsConfirmation else { return }
        while isConfigured, let next = outbox.first {
            do {
                try await send(next.text)
                outbox.removeFirst()
                // The server allows one message per second per Mac.
                if !outbox.isEmpty { try? await Task.sleep(for: .seconds(1.1)) }
            } catch {
                Self.log.error("Outbox send failed: \(Self.logSummary(error), privacy: .public)")
                return
            }
        }
    }

    func sendTestMessage() async throws {
        let host = Host.current().localizedName ?? "your Mac"
        try await send("👋 Test message from Relay on \(host).")
    }
}
