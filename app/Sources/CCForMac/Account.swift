import CCCoreLink
import CCForMacUI
import CCPairing
import CCStudioModel
import Foundation
import os
import Security

/// What the app says of signing in: that the window opened, and whether somebody is signed
/// in. Never an address, a code or a session.
@MainActor private let log = Logger(subsystem: "com.commitcycle.mac", category: "account")

/// The person's session, in the login keychain (CC-37): one generic password item a service,
/// named for the service's address, apart from the machine keys. Its data is the session;
/// its generic attribute is who signed in, their address and organizations, which the app
/// reads without asking; the session it reads only to hand it to the core.
///
/// Never synchronizable, never in the data protection keychain, and with the access list
/// SecItemAdd gives an item: the app that stored it reads it without asking, and any other
/// only once the person allows it. Nothing else in the app reads or writes a session: no
/// file, no defaults, no log, no environment.
struct KeychainSessionStore: SessionStore {
    /// The service of every session the app holds: not the machine keys'.
    static let service = "com.commitcycle.mac.session"

    func people() throws -> [SignedInPerson] {
        var query = Self.query()
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw KeychainKeyStore.Failure(status: status) }
        let items = result as? [[String: Any]] ?? []
        let decoder = JSONDecoder()
        return items.compactMap { item in
            guard let facts = item[kSecAttrGeneric as String] as? Data else { return nil }
            return try? decoder.decode(SignedInPerson.self, from: facts)
        }
        .sorted { $0.base < $1.base }
    }

    func session(base: String) throws -> String {
        var query = Self.query(base)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { throw KeychainKeyStore.Failure(status: status) }
        guard let data = result as? Data, let session = String(data: data, encoding: .utf8) else {
            throw KeychainKeyStore.Failure(status: errSecDecode)
        }
        return session
    }

    func save(_ person: SignedInPerson, session: String) throws {
        let facts = try JSONEncoder().encode(person)
        let attributes: [String: Any] = [
            kSecValueData as String: Data(session.utf8),
            kSecAttrGeneric as String: facts,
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

/// The Account window (CC-37), and the flow behind it: sign in at CC's service with an
/// emailed code, through the core; the session in the Keychain, handed to the core at each
/// start and after each change; the person's sessions, and Sign out. The Studio's pages
/// decide as the person signed in, on the boards of their organizations.
@MainActor
final class AppAccount {
    let flow: AccountFlow
    private let windows: CCWindowController

    init(core: CoreModel, store: any SessionStore, studio: StudioModel, windows: CCWindowController) {
        self.windows = windows
        let link: any AccountCore = if let supervisor = core.supervisor { supervisor } else { NoAccountCore() }
        flow = AccountFlow(core: link, store: store, base: CCAddress.base, studio: studio)
        let who = flow.person == nil ? "nobody is signed in" : "somebody is signed in"
        log.notice("account: \(who, privacy: .public) at launch")
    }

    /// Opens the Account window, or brings it forward: from CC's menu. Signed in, the
    /// person's sessions are read again.
    func show() {
        let model = flow
        windows.show(CCAccountPage.screen) { CCAccountView(model: model) }
        flow.shown()
        log.notice("account: the window opened")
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
}
