import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import os
import Security

/// What the app says of signing in: that Settings showed its Account tab or left it, and whether
/// somebody is signed in. Never an address, a code or a session.
@MainActor private let log = Logger(subsystem: "com.commitcycle.mac", category: "account")

/// The person's session, in the login keychain (CC-37): one generic password item a service,
/// named for the service's address, apart from the machine keys. Its data is one
/// ``SessionItem``, the session and who signed in, their address and organizations,
/// together: all of it behind the item's access list. No attribute says anything of the
/// person: the account and the label name the service's address, and nothing else.
///
/// Never synchronizable, never in the data protection keychain, and with the access list
/// SecItemAdd gives an item: the app that stored it reads it without asking, and any other,
/// another build of the app included, only once the person allows it. Nothing else in the
/// app reads or writes a session: no file, no defaults, no log, no environment.
struct KeychainSessionStore: SessionStore {
    /// The service of every session the app holds: not the machine keys'.
    static let service = "com.commitcycle.mac.session"

    /// The services a session is kept for: the items' accounts, which the Keychain lists
    /// without reading any item's data.
    private func services() throws -> [String] {
        var query = Self.query()
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw KeychainKeyStore.Failure(status: status) }
        let items = result as? [[String: Any]] ?? []
        return items.compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    }

    /// The item kept for `base`, read from its data.
    private func item(base: String) throws -> SessionItem {
        var query = Self.query(base)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { throw KeychainKeyStore.Failure(status: status) }
        guard let data = result as? Data, let item = try? SessionItem(data: data) else {
            throw KeychainKeyStore.Failure(status: errSecDecode)
        }
        return item
    }

    /// Each one read from its item's data: one that cannot be read is left out, and stays
    /// until a sign-in at its service replaces it or a sign-out deletes it.
    func people() throws -> [SignedInPerson] {
        try services().compactMap { try? item(base: $0).person }
    }

    func session(base: String) throws -> String {
        try item(base: base).session
    }

    func save(_ person: SignedInPerson, session: String) throws {
        let data = try SessionItem(session: session, person: person).data()
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrLabel as String: "CC: signed in at \(person.host)",
        ]
        let updated = SecItemUpdate(Self.query(person.base) as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw KeychainKeyStore.Failure(status: updated) }
        let item = Self.query(person.base).merging(attributes) { _, new in new }
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw KeychainKeyStore.Failure(status: added) }
    }

    func delete(base: String) throws {
        let status = SecItemDelete(Self.query(base) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainKeyStore.Failure(status: status) }
    }

    /// The app's sessions, or the one at a service, in the file-based keychains only, and
    /// never one that synchronizes.
    private static func query(_ base: String? = nil) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecUseDataProtectionKeychain as String: false,
            kSecAttrSynchronizable as String: false,
        ]
        if let base { query[kSecAttrAccount as String] = base }
        return query
    }
}

/// The account (CC-37), the flow behind Settings' Account tab (CC-77): sign in at CC's service
/// with an emailed code, through the core; the session in the Keychain, handed to the core at
/// each start and after each change; the person's sessions, and Sign out. The Studio's pages
/// decide as the person signed in, on the boards of their organizations. CC's menu's account
/// row opens Settings at the tab, which shows the Account window's view on this flow, as the
/// window did, and reads the person's sessions again each time it shows.
@MainActor
final class AppAccount {
    let flow: AccountFlow

    init(core: CoreModel, store: any SessionStore, studio: StudioModel) {
        let link: any AccountCore = if let supervisor = core.supervisor { supervisor } else { NoAccountCore() }
        flow = AccountFlow(core: link, store: store, base: CCAddress.base, studio: studio)
        let who = flow.person == nil ? "nobody is signed in" : "somebody is signed in"
        log.notice("account: \(who, privacy: .public) at launch")
    }

    /// Settings shown at its Account tab (CC-77): signed in, the person's sessions are read again,
    /// as the Account window read them as it opened, and their projects are asked for while the
    /// tab shows (CC-75).
    func shown() {
        flow.shown()
        log.notice("account: shown in Settings")
    }

    /// The Account tab stopped showing, for another tab or as Settings closed (CC-77): the
    /// person's projects are asked for no more, as when the Account window closed (CC-75).
    func hidden() {
        flow.hidden()
        log.notice("account: no longer shown in Settings")
    }
}

/// The account's core when the build has none: every request fails, saying so.
struct NoAccountCore: AccountCore {
    func authCode(base: String, email: String, timeout: Duration) async throws -> AuthCode.Result {
        throw CoreSupervisor.Failure.notStarted
    }

    func authVerify(base: String, email: String, code: String, timeout: Duration) async throws -> AuthVerify.Result {
        throw CoreSupervisor.Failure.notStarted
    }

    func sessionList(base: String, timeout: Duration) async throws -> SessionList.Result {
        throw CoreSupervisor.Failure.notStarted
    }

    func sessionRevoke(base: String, session: String, timeout: Duration) async throws -> SessionRevoke.Result {
        throw CoreSupervisor.Failure.notStarted
    }

    func authLogout(base: String, timeout: Duration) async throws -> AuthLogout.Result {
        throw CoreSupervisor.Failure.notStarted
    }

    func sessionsChanged(timeout: Duration) async throws -> [String] {
        throw CoreSupervisor.Failure.notStarted
    }

    // CC-75
    func accountRead(base: String, timeout: Duration) async throws -> AccountRead.Answer {
        throw CoreSupervisor.Failure.notStarted
    }
}
