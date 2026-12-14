import Foundation

enum RelayError: LocalizedError {
    case notConnected
    case server(status: Int, code: String, message: String)
    case invalidResponse
    case misconfigured

    var errorDescription: String? {
        switch self {
        case .notConnected: return "Connect Telegram first."
        case .server(_, _, let message): return message
        case .invalidResponse: return "Unexpected response from the Relay server."
        case .misconfigured: return "This build has no Relay server address (RelayServerURL in Info.plist)."
        }
    }

    var status: Int? {
        if case .server(let status, _, _) = self { return status }
        return nil
    }
}

/// Client for the Relay server (github.com/brkyurun/relay-backend), which owns the shared
/// Telegram bot and forwards alerts to the chat this Mac is paired with.
struct RelayClient {
    struct Pairing: Decodable {
        let code: String
        let link: URL
        let expiresAt: TimeInterval
        let botUsername: String
        /// Only present when a new device is created.
        let token: String?
    }

    struct Status: Decodable {
        let paired: Bool
        let chatName: String?
    }

    private struct ErrorBody: Decodable {
        let error: String
        let message: String
    }

    let baseURL: URL
    var token: String?
    var session: URLSession = .shared

    /// The server address baked into the app's Info.plist.
    static var configuredURL: URL? {
        guard let string = Bundle.main.object(forInfoDictionaryKey: "RelayServerURL") as? String,
              let url = URL(string: string), url.scheme == "https" else { return nil }
        return url
    }

    private func request(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> (Data, Int) {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = method
        request.timeoutInterval = 20
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RelayError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            if let err = try? JSONDecoder().decode(ErrorBody.self, from: data) {
                throw RelayError.server(status: http.statusCode, code: err.error, message: err.message)
            }
            throw RelayError.server(status: http.statusCode, code: "http", message: "Relay server error \(http.statusCode).")
        }
        return (data, http.statusCode)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw RelayError.invalidResponse }
    }

    /// Registers this Mac. The returned pairing carries the device token to keep in Keychain.
    func createDevice() async throws -> Pairing {
        try decode(Pairing.self, try await request("POST", "v1/devices").0)
    }

    /// A fresh pairing code for an existing device (to connect again or to another chat).
    func newPairing() async throws -> Pairing {
        try decode(Pairing.self, try await request("POST", "v1/devices/me/pairing").0)
    }

    func status() async throws -> Status {
        try decode(Status.self, try await request("GET", "v1/devices/me").0)
    }

    func send(_ text: String) async throws {
        _ = try await request("POST", "v1/send", body: ["text": text])
    }

    private struct Rotated: Decodable { let token: String }

    /// Asks for a new device token. The current one keeps working until the new one is used.
    func rotateToken() async throws -> String {
        try decode(Rotated.self, try await request("POST", "v1/devices/me/rotate").0).token
    }

    func deleteDevice() async throws {
        _ = try await request("DELETE", "v1/devices/me")
    }
}
