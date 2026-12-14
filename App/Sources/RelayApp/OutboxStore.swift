import CryptoKit
import Foundation

/// An alert waiting to be sent.
struct QueuedAlert: Codable, Equatable {
    var text: String
    var queuedAt: Date
}

/// Keeps unsent alerts on disk, encrypted, so message previews never sit in plain text.
///
/// The queue is sealed with AES-GCM using a random key kept in the Keychain, written to
/// Application Support with owner-only permissions and excluded from backups. It holds
/// at most `maxCount` alerts, and alerts older than `maxAge` are dropped.
struct OutboxStore {
    static let maxCount = 50
    static let maxAge: TimeInterval = 24 * 60 * 60

    private let keychain = KeychainStore(service: "com.brkyurun.relay", account: "outbox-key")
    private let fileURL: URL

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "com.brkyurun.relay", directoryHint: .isDirectory)
        fileURL = base.appending(path: "outbox.sealed")
    }

    /// Drops alerts past the age limit and keeps only the newest `maxCount`.
    static func pruned(_ alerts: [QueuedAlert], now: Date = .now) -> [QueuedAlert] {
        let fresh = alerts.filter { now.timeIntervalSince($0.queuedAt) < maxAge }
        return Array(fresh.suffix(maxCount))
    }

    func load() -> [QueuedAlert] {
        guard let sealed = try? Data(contentsOf: fileURL),
              let key = try? existingKey(),
              let box = try? AES.GCM.SealedBox(combined: sealed),
              let plain = try? AES.GCM.open(box, using: key),
              let alerts = try? JSONDecoder().decode([QueuedAlert].self, from: plain)
        else { return [] }
        return Self.pruned(alerts)
    }

    func save(_ alerts: [QueuedAlert]) {
        if alerts.isEmpty {
            clear()
            return
        }
        do {
            let plain = try JSONEncoder().encode(alerts)
            guard let sealed = try AES.GCM.seal(plain, using: try key()).combined else { return }
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try sealed.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            var url = fileURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        } catch {
            // Never fall back to plain text: an alert that can't be stored safely is dropped.
        }
    }

    /// Deletes the queue and its key, so nothing already written can be decrypted again.
    func clear() {
        try? FileManager.default.removeItem(at: fileURL)
        try? keychain.delete()
    }

    private func existingKey() throws -> SymmetricKey? {
        guard let encoded = try keychain.read(), let data = Data(base64Encoded: encoded) else { return nil }
        return SymmetricKey(data: data)
    }

    private func key() throws -> SymmetricKey {
        if let key = try existingKey() { return key }
        let key = SymmetricKey(size: .bits256)
        try keychain.save(key.withUnsafeBytes { Data($0) }.base64EncodedString())
        return key
    }
}
