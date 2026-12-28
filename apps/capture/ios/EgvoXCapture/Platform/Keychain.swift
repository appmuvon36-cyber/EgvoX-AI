import CaptureCore
import Foundation
import Security

/// Keychain items of this app. Never synchronized, never included in backups, readable only on this phone.
///
/// Items are available after the first unlock because background transfers need the session while the phone is locked.
struct Keychain: Sendable {
    struct Item: RawRepresentable, Hashable, Sendable {
        let rawValue: String

        static let session = Item(rawValue: "session")
        static let installID = Item(rawValue: "install-id")
        static let databaseKey = Item(rawValue: "database-key")
        /// The device key that wraps the keys of one account's recordings. It outlives the session (SEC-APP-9).
        static func recordingsKey(_ account: String) -> Item { Item(rawValue: "recordings-key.\(account)") }
    }

    struct Failure: Error, Equatable { let status: OSStatus }

    var service = "ai.egvox.capture"

    func data(_ item: Item) throws -> Data? {
        var query = attributes(item)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(status: status) }
        return result as? Data
    }

    func set(_ data: Data, for item: Item) throws {
        let values: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(attributes(item) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(attributes(item).merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func remove(_ item: Item) throws {
        let status = SecItemDelete(attributes(item) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }

    func removeAll() throws {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecUseDataProtectionKeychain: true]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }

    private func attributes(_ item: Item) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: item.rawValue,
         kSecAttrSynchronizable: false, kSecUseDataProtectionKeychain: true]
    }
}

extension Keychain: SessionStore {
    func load() throws -> Session? {
        try data(.session).map { try JSONDecoder().decode(Session.self, from: $0) }
    }

    func save(_ session: Session) throws {
        try set(JSONEncoder().encode(session), for: .session)
    }

    func clear() throws { try remove(.session) }
}

/// The Keychain outlives app removal. Without this, reinstalling the app would silently restore the previous session.
struct InstallationGuard {
    let directory: URL
    let keychain: Keychain

    func purgeLeftoversOfRemovedInstall() throws {
        // A file rather than UserDefaults, which reads as empty when the app is prewarmed before the first unlock.
        let marker = directory.appending(path: "installed")
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        try keychain.removeAll()
        try Data().write(to: marker, options: .noFileProtection)
    }
}
