import Foundation

enum TelegramError: LocalizedError {
    case notConfigured(String)
    case api(code: Int?, description: String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .notConfigured(let message): return message
        case .api(let code, let description):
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

    struct Chat: Decodable, Hashable {
        let id: Int64
        let type: String
        let title: String?
        let username: String?
        let first_name: String?

        var displayName: String {
            title ?? first_name ?? username.map { "@\($0)" } ?? String(id)
        }
    }

    private struct Update: Decodable {
        struct Msg: Decodable { let chat: Chat }
        let update_id: Int
        let message: Msg?
        let channel_post: Msg?
    }

    private func call<Result: Decodable>(_ method: String, body: [String: Any]) async throws -> Result {
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/\(method)") else {
            throw TelegramError.notConfigured("The bot token contains invalid characters.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 20

        let (data, _) = try await session.data(for: request)
        guard let envelope = try? JSONDecoder().decode(Envelope<Result>.self, from: data) else {
            throw TelegramError.invalidResponse
        }
        guard envelope.ok, let result = envelope.result else {
            throw TelegramError.api(code: envelope.error_code, description: envelope.description ?? "Unknown error")
        }
        return result
    }

    /// https://core.telegram.org/bots/api#sendmessage
    func sendMessage(chatID: String, text: String) async throws {
        let _: Message = try await call("sendMessage", body: [
            "chat_id": chatID,
            "text": text,
            "disable_web_page_preview": true,
        ])
    }

    /// Chats that recently messaged the bot. Used to help find the chat ID.
    /// https://core.telegram.org/bots/api#getupdates
    func recentChats() async throws -> [Chat] {
        let updates: [Update] = try await call("getUpdates", body: ["limit": 100, "timeout": 0])
        var seen = Set<Int64>()
        var chats: [Chat] = []
        for update in updates.reversed() {
            guard let chat = (update.message ?? update.channel_post)?.chat, !seen.contains(chat.id) else { continue }
            seen.insert(chat.id)
            chats.append(chat)
        }
        return chats
    }
}
