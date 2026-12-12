import CCStudioModel
import Foundation
import Security

/// The app's machine keys, in the login keychain: one generic password item a key, named
/// for its board (`tenant/repo`, or `tenant/repo#previous` for an older key the board has
/// not revoked yet), with the board's address in its comment.
///
/// Never synchronizable, never in the data protection keychain, and with the access list
/// SecItemAdd gives an item: the app that stored it reads it without asking, and any
/// other, the core included, only once the person allows it. Each new ad hoc build of the
/// app is another app to the Keychain, so it asks once per key until it is signed with a
/// Developer ID. Nothing else in the app reads or writes a key: no file, no defaults, no
/// log, no environment.
struct KeychainKeyStore: KeyStore {
    /// The service of every key the app holds.
    static let service = "com.commitcycle.mac.machine-key"

    /// What the Keychain answered, in its own words. Never the key.
    struct Failure: Error, CustomStringConvertible {
        let status: OSStatus

        var description: String {
            let words = SecCopyErrorMessageString(status, nil).map { $0 as String } ?? "no words for it"
            return "The Keychain answered \(status): \(words)"
        }
    }

    func entries() throws -> [KeyEntry] {
        var query = Self.query()
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw Failure(status: status) }
        let items = result as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard let account = item[kSecAttrAccount as String] as? String else { return nil }
            return KeyEntry(account: account, base: item[kSecAttrComment as String] as? String ?? "")
        }
    }

    func value(of entry: KeyEntry) throws -> String {
        var query = Self.query(entry.account)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { throw Failure(status: status) }
        guard let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
            throw Failure(status: errSecDecode)
        }
        return key
    }

    func save(_ entry: KeyEntry, value: String) throws {
        let data = Data(value.utf8)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrComment as String: entry.base,
            kSecAttrLabel as String: Self.label(entry),
        ]
        let updated = SecItemUpdate(Self.query(entry.account) as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw Failure(status: updated) }
        let item = Self.query(entry.account).merging(attributes) { _, new in new }
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw Failure(status: added) }
    }

    func rename(_ entry: KeyEntry, to place: KeyEntry) throws {
        let attributes: [String: Any] = [
            kSecAttrAccount as String: place.account,
            kSecAttrComment as String: place.base,
            kSecAttrLabel as String: Self.label(place),
        ]
        let status = SecItemUpdate(Self.query(entry.account) as CFDictionary, attributes as CFDictionary)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func delete(_ entry: KeyEntry) throws {
        let status = SecItemDelete(Self.query(entry.account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }

    /// The app's keys, or one of them, in the file-based keychains only, and never one that
    /// synchronizes.
    private static func query(_ account: String? = nil) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecUseDataProtectionKeychain as String: false,
            kSecAttrSynchronizable as String: false,
        ]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    /// The item's name in Keychain Access.
    private static func label(_ entry: KeyEntry) -> String {
        entry.generation == 0 ? "CC: \(entry.board)" : "CC: \(entry.board), an older key"
    }
}
