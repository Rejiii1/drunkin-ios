import CryptoKit
import Foundation
import Security

/// One JSON file per tasting in Application Support, written atomically and
/// encrypted at rest by iOS Data Protection. Nothing leaves the phone except
/// what the user sends to their table or shares as a file.
struct TastingStore {
    let directory: URL

    static func live() -> TastingStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return TastingStore(directory: base.appendingPathComponent("Tastings", isDirectory: true))
    }

    private func ensureDirectory() throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
    }

    private func url(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).json") }

    func loadAll() -> [Tasting] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        let decoder = JSONDecoder()
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            guard let data = try? Data(contentsOf: file) else { return nil }
            return try? decoder.decode(Tasting.self, from: data)
        }
    }

    func save(_ t: Tasting) throws {
        try ensureDirectory()
        let data = try JSONEncoder().encode(t)
        try data.write(to: url(t.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: url(id))
    }

    func deleteAll() {
        try? FileManager.default.removeItem(at: directory)
    }
}

/// Saves tastings off the main thread. A burst of edits to one tasting is one
/// write of the newest copy, so scoring and typing never wait on the disk.
final class TastingWriter: @unchecked Sendable {
    private let store: TastingStore
    private let queue = DispatchQueue(label: "tasting.writer", qos: .userInitiated)
    private let lock = NSLock()
    private var waiting: [UUID: Tasting] = [:]
    /// Called on the main queue after each write: true when it worked.
    var onResult: ((Bool) -> Void)?

    init(store: TastingStore) { self.store = store }

    func save(_ t: Tasting) {
        lock.lock()
        let first = waiting.isEmpty
        waiting[t.id] = t
        lock.unlock()
        // One write is already on its way and will take this along.
        if first { queue.asyncAfter(deadline: .now() + 0.2) { self.write() } }
    }

    func delete(_ id: UUID) {
        lock.lock()
        waiting[id] = nil
        lock.unlock()
        queue.async { self.store.delete(id) }
    }

    func deleteAll() {
        lock.lock()
        waiting = [:]
        lock.unlock()
        queue.async { self.store.deleteAll() }
    }

    /// Returns once everything handed over so far is on disk.
    func flush() { queue.sync { write() } }

    private func write() {
        lock.lock()
        let batch = waiting
        waiting = [:]
        lock.unlock()
        guard !batch.isEmpty else { return }
        var ok = true
        for t in batch.values {
            do { try store.save(t) } catch { ok = false }
        }
        DispatchQueue.main.async { self.onResult?(ok) }
    }
}

/// Rejoin tokens live in the Keychain, this device only, never in backups.
enum Keychain {
    private static let service = (Bundle.main.bundleIdentifier ?? "drunkin") + ".rejoin"

    static func set(_ value: String, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func remove(_ account: String) {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ] as CFDictionary)
    }

    static func removeAll() {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ] as CFDictionary)
    }
}

enum Secrets {
    static func token() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "No secure randomness available")
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func joinCode() -> String {
        var rng = SystemRandomNumberGenerator()
        return String(format: "%06d", Int.random(in: 0..<1_000_000, using: &rng))
    }

    static func sha256(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Compares two secrets without leaking how many leading characters match.
    static func equal(_ a: String, _ b: String) -> Bool {
        let x = Array(sha256(a).utf8), y = Array(sha256(b).utf8)
        var diff: UInt8 = 0
        for i in 0..<x.count { diff |= x[i] ^ y[i] }
        return diff == 0
    }
}
