import Foundation

enum TelegramError: LocalizedError {
    case notConfigured(String)
    case api(code: Int?, description: String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .notConfigured(let message): return message
        case .api(let code, let description):
            if code == 401 { return "Telegram didn't accept that token. Copy it again from BotFather." }
            if code == 403 { return "The bot can't message you yet. Press Start in your chat with the bot." }
            if let code { return "Telegram error \(code): \(description)" }
            return "Telegram error: \(description)"
        case .invalidResponse: return "Unexpected response from Telegram."
        }
    }
}

/// Tiny client for the Telegram Bot API (https://core.telegram.org/bots/api).
struct TelegramClient {
    let token: String
    var session: URLSession = .shared

    private struct Envelope<Result: Decodable>: Decodable {
        let ok: Bool
        let result: Result?
        let description: String?
        let error_code: Int?
    }

    private struct Message: Decodable {
        let message_id: Int
    }

    struct Bot: Decodable {
        let id: Int64
        let first_name: String
        let username: String?
    }

    struct Chat: Decodable, Hashable {
        let id: Int64
        let type: String
        let title: String?
        let username: String?
        let first_name: String?
        let last_name: String?

        var displayName: String {
            if let title { return title }
            let full = [first_name, last_name].compactMap { $0 }.joined(separator: " ")
            if !full.isEmpty { return full }
            return username.map { "@\($0)" } ?? String(id)
        }
    }

    private struct Update: Decodable {
        struct Msg: Decodable { let chat: Chat }
        let update_id: Int
        let message: Msg?
    }

    private func call<Result: Decodable>(_ method: String, body: [String: Any], timeout: TimeInterval = 20) async throws -> Result {
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/\(method)") else {
            throw TelegramError.notConfigured("The bot token contains invalid characters.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = timeout

        let (data, _) = try await session.data(for: request)
        guard let envelope = try? JSONDecoder().decode(Envelope<Result>.self, from: data) else {
            throw TelegramError.invalidResponse
        }
        guard envelope.ok, let result = envelope.result else {
            throw TelegramError.api(code: envelope.error_code, description: envelope.description ?? "Unknown error")
        }
        return result
    }

    /// https://core.telegram.org/bots/api#getme
    func getMe() async throws -> Bot {
        try await call("getMe", body: [:])
    }

    /// https://core.telegram.org/bots/api#sendmessage
    func sendMessage(chatID: String, text: String) async throws {
        let _: Message = try await call("sendMessage", body: [
            "chat_id": chatID,
            "text": text,
            "link_preview_options": ["is_disabled": true],
        ])
    }

    /// Long-polls getUpdates and returns the first private chat that messages the
    /// bot after this call starts. Older, already-pending messages are skipped.
    /// Cancel the surrounding Task to stop waiting.
    /// https://core.telegram.org/bots/api#getupdates
    func waitForNextPrivateChat() async throws -> Chat {
        let pending: [Update] = try await call("getUpdates", body: ["offset": -1, "timeout": 0])
        var offset = (pending.last?.update_id ?? -1) + 1

        while true {
            try Task.checkCancellation()
            let updates: [Update] = try await call(
                "getUpdates",
                body: ["offset": offset, "timeout": 25, "allowed_updates": ["message"]],
                timeout: 35
            )
            for update in updates {
                offset = update.update_id + 1
                if let chat = update.message?.chat, chat.type == "private" {
                    // Acknowledge so the update isn't delivered again.
                    let _: [Update] = try await call("getUpdates", body: ["offset": offset, "timeout": 0])
                    return chat
                }
            }
        }
    }
}
