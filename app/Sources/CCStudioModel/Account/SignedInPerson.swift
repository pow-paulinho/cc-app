import Foundation

// Signing in on the Mac (CC-37): the person the board's service signed in with an emailed
// code, and where the app keeps their session. The session is a secret like a machine key:
// in the Keychain, an item of its own that only the app reads, and in the core's memory,
// handed over the way keys are. Never in a file, a log, the environment, an error or a
// message other than the one that hands it to the core.

/// The person signed in on this Mac at the board's service, as its verify answer named them:
/// never their session.
public struct SignedInPerson: Codable, Hashable, Sendable {
    /// An organization the person belongs to, by the name its boards' tenant has.
    public struct Membership: Codable, Hashable, Sendable {
        public var organization: String
        /// An owner of the organization answers requests on zones whose owner is a placeholder.
        public var isOwner: Bool

        public init(organization: String, isOwner: Bool) {
            self.organization = organization
            self.isOwner = isOwner
        }
    }

    /// The service's address, such as https://dash.commitcycle.com.
    public var base: String
    /// The address the board signed in, and records a decision in.
    public var email: String
    public var memberships: [Membership]
    /// When this Mac signed in: the session lasts 30 days from it.
    public var signedInAt: Date

    public init(base: String, email: String, memberships: [Membership], signedInAt: Date) {
        self.base = base
        self.email = email
        self.memberships = memberships
        self.signedInAt = signedInAt
    }

    /// The service's host, as the app names it: dash.commitcycle.com.
    public var host: String {
        URL(string: base)?.host ?? base
    }

    /// Whether the person belongs to the organization of `board`, as of their sign-in: the
    /// board takes their decisions only then.
    public func belongs(to board: BoardName) -> Bool {
        memberships.contains { $0.organization == board.tenant }
    }

    /// Whether the person owns the organization of `board`, as of their sign-in.
    public func ownsOrganization(of board: BoardName) -> Bool {
        memberships.contains { $0.organization == board.tenant && $0.isOwner }
    }

    /// The board's own words for when a session lasts: 30 days (identity.ts:365).
    public static let sessionDays = 30
    /// How long a mailed code lasts: 10 minutes (identity.ts:359).
    public static let codeLifetime: TimeInterval = 10 * 60
}

/// Where the app keeps the person's session: the Keychain, in the app (macOS only), an item
/// of its own for each service; memory in the tests and the catalog. Nothing else holds it.
public protocol SessionStore: Sendable {
    /// Every person signed in, without their session. Reading these never asks the person anything.
    func people() throws -> [SignedInPerson]
    /// The session of the person signed in at `base`.
    func session(base: String) throws -> String
    /// Keeps the person and their session, in place of whoever was signed in at their service.
    func save(_ person: SignedInPerson, session: String) throws
    /// Forgets the person signed in at `base`, and their session. Forgetting none is no error.
    func delete(base: String) throws
}

/// The store in memory only: the tests', and the catalog's.
public final class SessionMemory: SessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var held: [String: (person: SignedInPerson, session: String)] = [:]
    /// Each save, failing with this error when set.
    public var failure: (any Error)?

    public init() {}

    public func people() throws -> [SignedInPerson] {
        lock.lock()
        defer { lock.unlock() }
        return held.values.map(\.person).sorted { $0.base < $1.base }
    }

    public func session(base: String) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let session = held[base]?.session else { throw SessionMemoryMissing() }
        return session
    }

    public func save(_ person: SignedInPerson, session: String) throws {
        lock.lock()
        defer { lock.unlock() }
        if let failure { throw failure }
        held[person.base] = (person, session)
    }

    public func delete(base: String) throws {
        lock.lock()
        defer { lock.unlock() }
        held.removeValue(forKey: base)
    }
}

/// The memory store holds no session for the service asked.
struct SessionMemoryMissing: Error, CustomStringConvertible {
    var description: String { "No session is kept for that service." }
}
