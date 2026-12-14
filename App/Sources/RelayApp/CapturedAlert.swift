import Foundation

/// One notification read from Outlook or Teams.
struct CapturedAlert: Equatable {
    var appName: String
    var sender: String?
    var preview: String?

    /// One line for this alert. Without previews it names only the app and the sender,
    /// so no message content leaves the Mac.
    func line(includePreview: Bool) -> String {
        let who = sender.map { "from \($0)" } ?? ""
        guard includePreview, let preview, !preview.isEmpty else {
            return ["New \(appName) message", who].filter { !$0.isEmpty }.joined(separator: " ")
        }
        return "\(appName)\(sender.map { " · \($0)" } ?? ""): \(preview)"
    }

    /// The Telegram message for a batch of alerts: one message, with a "-----" line
    /// between notifications.
    static func message(for alerts: [CapturedAlert], includePreviews: Bool) -> String {
        alerts.map { $0.line(includePreview: includePreviews) }.joined(separator: "\n-----\n")
    }
}
