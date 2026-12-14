import AppKit
import ApplicationServices

/// A notification banner as read from Notification Center through Accessibility.
struct Banner: Equatable {
    /// Every text in the banner, in on-screen order.
    var texts: [String]
    /// The banner's accessibility description (often "<App>, <title>, <body>").
    var summary: String

    var fingerprint: String { ([summary] + texts).joined(separator: "|") }
}

/// Reads notification banners drawn by Notification Center (com.apple.notificationcenterui)
/// with an AXObserver, plus a 1-second poll as a fallback, and reports each new banner once.
///
/// This needs Accessibility permission for Relay. It's built on the capture spike; the
/// banner structure isn't public API, so `BannerParser` keeps the guessing in one place.
@MainActor
final class NotificationCapture {
    static let notificationCenterBundleID = "com.apple.notificationcenterui"

    var onBanner: ((Banner) -> Void)?

    private var pid: pid_t = 0
    private var observer: AXObserver?
    private var timer: Timer?
    private var seen: [String: Date] = [:]
    private var primed = false

    private(set) var isRunning = false

    static var hasPermission: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that sends the user to Privacy & Security › Accessibility.
    static func requestPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        primed = false
        scan()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scan() }
        }
    }

    func stop() {
        isRunning = false
        timer?.invalidate()
        timer = nil
        detach()
        seen = [:]
    }

    // MARK: Observing

    private func detach() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        pid = 0
    }

    private func attachIfNeeded() {
        guard let app = NSRunningApplication.runningApplications(
            withBundleIdentifier: Self.notificationCenterBundleID
        ).first else {
            detach()
            return
        }
        guard app.processIdentifier != pid else { return }
        detach()
        pid = app.processIdentifier

        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let capture = Unmanaged<NotificationCapture>.fromOpaque(refcon).takeUnretainedValue()
            // Give the banner a moment to fill in its text before reading it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated { capture.scan() }
            }
        }
        var created: AXObserver?
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return }
        let appElement = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXWindowCreatedNotification, kAXCreatedNotification, kAXLayoutChangedNotification] {
            AXObserverAddNotification(created, appElement, name as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        observer = created
    }

    /// Reads every banner on screen and reports the ones not seen in the last 10 minutes.
    /// Banners already on screen when capture starts are skipped.
    func scan() {
        guard isRunning, Self.hasPermission else { return }
        attachIfNeeded()
        guard pid != 0 else { return }

        let appElement = AXUIElementCreateApplication(pid)
        let windows = (AX.value(appElement, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        var elements: [AXUIElement] = []
        for window in windows { AX.findBanners(window, into: &elements) }
        if elements.isEmpty { elements = windows } // Fallback if the subrole guess is wrong.

        let now = Date()
        seen = seen.filter { now.timeIntervalSince($0.value) < 600 }

        for element in elements {
            var texts: [String] = []
            AX.collectTexts(element, into: &texts)
            let summary = AX.string(element, kAXDescriptionAttribute) ?? ""
            guard !(texts.isEmpty && summary.isEmpty) else { continue }
            let banner = Banner(texts: texts, summary: summary)
            guard seen[banner.fingerprint] == nil else { continue }
            seen[banner.fingerprint] = now
            if primed { onBanner?(banner) }
        }
        primed = true
    }
}

/// Small Accessibility helpers.
enum AX {
    static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        (value(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    static func collectTexts(_ element: AXUIElement, depth: Int = 0, into out: inout [String]) {
        guard depth < 20 else { return }
        if string(element, kAXRoleAttribute) == kAXStaticTextRole,
           let text = string(element, kAXValueAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            out.append(text)
        }
        for child in children(element) { collectTexts(child, depth: depth + 1, into: &out) }
    }

    static func findBanners(_ element: AXUIElement, depth: Int = 0, into out: inout [AXUIElement]) {
        guard depth < 20 else { return }
        if let subrole = string(element, kAXSubroleAttribute), subrole.hasPrefix("AXNotificationCenter") {
            out.append(element)
            return
        }
        for child in children(element) { findBanners(child, depth: depth + 1, into: &out) }
    }
}

/// Turns a banner into a `CapturedAlert` for one of the watched apps.
enum BannerParser {
    /// Names a banner may use for an app: "Microsoft Teams" also matches "Teams".
    static func names(for app: WatchedApp) -> [String] {
        var names = [app.name]
        if app.name.hasPrefix("Microsoft ") { names.append(String(app.name.dropFirst("Microsoft ".count))) }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) {
            names.append(FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
        }
        return Array(Set(names.filter { !$0.isEmpty }))
    }

    /// Apps whose banners are never relayed: Relay's own Telegram messages would otherwise
    /// come back as new alerts ("New Microsoft Outlook message from …").
    static let ignoredAppNames = ["telegram"]

    /// How Relay's own Telegram messages begin. A banner line that starts this way is
    /// Relay's message shown by some other app, never a real Outlook or Teams alert.
    /// Matching only line starts (not anywhere) means an email that merely mentions these
    /// words can't silence its own alert.
    static let ownPrefixes = ["new microsoft outlook message", "new microsoft teams message",
                              "microsoft outlook · ", "microsoft teams · ",
                              "👋 test message from relay", "✅ connected to relay", "👋 relay on your mac"]
    /// The Relay bot's usernames, which only Relay's own messages name.
    static let botNames = ["relaymacbot", "relaybot"]

    /// Whether a banner shows one of Relay's own messages.
    static func isOwnMessage(_ banner: Banner) -> Bool {
        let lines = (banner.texts + banner.summary.components(separatedBy: ", "))
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        return lines.contains { line in
            ownPrefixes.contains { line.hasPrefix($0) } || botNames.contains { line.contains("@\($0)") || line == $0 }
        }
    }

    /// Whether queued text is an echo of Relay's own message (it names the Relay bot).
    static func isRelayEcho(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("relaybot") || lower.contains("relaymacbot")
    }

    /// The app a banner names as its sender: the first part of its description
    /// ("Microsoft Teams, Ayşe, …"), or, without a description, its first text.
    static func appLabel(of banner: Banner) -> String {
        let summary = banner.summary.trimmingCharacters(in: .whitespaces)
        if !summary.isEmpty {
            return summary.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
        }
        return banner.texts.first ?? ""
    }

    /// The watched app a banner belongs to, if any. Matches only the banner's app
    /// identity, never its title or body, so a message that mentions "Microsoft Outlook"
    /// in another app (like Relay's own Telegram messages) isn't taken for an Outlook alert.
    ///
    /// Banners without a description are never matched: their label would be their first
    /// line, which the sender controls (a web notification titled "Microsoft Teams", or a
    /// contact named "Outlook"), so anyone could make their message pass as a work alert.
    static func app(for banner: Banner, in apps: [WatchedApp]) -> WatchedApp? {
        guard !banner.summary.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let label = appLabel(of: banner).lowercased()
        guard !label.isEmpty, !ignoredAppNames.contains(where: { label.contains($0) }) else { return nil }
        guard !isOwnMessage(banner) else { return nil }
        return apps.first { names(for: $0).contains { $0.lowercased() == label } }
    }

    /// Banner texts are usually [app name?, title (sender), subtitle?, body].
    static func alert(from banner: Banner, app: WatchedApp) -> CapturedAlert {
        let appNames = Set(names(for: app).map { $0.lowercased() })
        var parts = banner.texts.filter { !appNames.contains($0.lowercased()) && !isTimestamp($0) }
        if parts.isEmpty {
            // Fall back to the description, minus the app name.
            parts = banner.summary
                .components(separatedBy: ", ")
                .filter { !appNames.contains($0.lowercased()) && !$0.isEmpty }
        }
        // The first line is usually the sender. When it doesn't look like a name (a meeting
        // reminder, a subject line, a group chat's last message), treat it as content, so it
        // stays on the Mac when previews are off.
        let sender = parts.first.flatMap { looksLikeName($0) ? $0 : nil }
        let preview = (sender == nil ? parts : Array(parts.dropFirst())).joined(separator: " — ")
        return CapturedAlert(appName: app.name, sender: sender, preview: preview.isEmpty ? nil : preview)
    }

    /// A person's or chat's name: short, a few words, no sentence punctuation.
    static func looksLikeName(_ text: String) -> Bool {
        let words = text.split(whereSeparator: \.isWhitespace)
        return text.count <= 40 && (1...5).contains(words.count)
            && text.rangeOfCharacter(from: CharacterSet(charactersIn: ":?!\n")) == nil
    }

    private static func isTimestamp(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower == "now" || lower == "şimdi" || lower.hasSuffix(" ago") || lower.range(of: #"^\d{1,2}[:.]\d{2}"#, options: .regularExpression) != nil
    }
}

/// Collects alerts and sends them as one message once things go quiet:
/// `delay` seconds after the latest alert, but never later than `cap` after the first.
@MainActor
final class AlertBatcher {
    private var pending: [CapturedAlert] = []
    private var firstAt: Date?
    private var task: Task<Void, Never>?

    var delay: () -> TimeInterval = { 30 }
    var cap: () -> TimeInterval = { 120 }
    var send: ([CapturedAlert]) async -> Void = { _ in }

    var count: Int { pending.count }

    func add(_ alert: CapturedAlert) {
        if pending.contains(alert) { return }
        pending.append(alert)
        let now = Date()
        if firstAt == nil { firstAt = now }
        let deadline = min(now.addingTimeInterval(delay()), firstAt!.addingTimeInterval(max(cap(), delay())))
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    func flush() async {
        task?.cancel()
        task = nil
        let batch = pending
        pending = []
        firstAt = nil
        if !batch.isEmpty { await send(batch) }
    }

    /// Drops anything waiting (relaying was turned off).
    func discard() {
        task?.cancel()
        task = nil
        pending = []
        firstAt = nil
    }
}
