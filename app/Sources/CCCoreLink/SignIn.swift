import Foundation

// Signing a person in (CC-37), as core/PROTOCOL.md describes it under "Signing in": the
// core asks the board's service for a code it mails the person, trades the code for a
// session labelled mac, lists and revokes the person's sessions and signs out, on the
// service's /v1/auth/ routes and nowhere else. The session is a secret like a machine key:
// auth.verify's answer hands it to the app once, the app keeps it in its Keychain, and
// session.set hands it back to the core, which holds it in memory only.

/// What a request to the service's sign-in routes met, when it is not what was asked for:
/// the board's refusal in its own words, or no usable answer.
public enum SignInStatus: String, Codable, Sendable, CaseIterable {
    /// auth.code: the board mailed a code.
    case sent
    /// auth.verify: the board took the code and made a session.
    case signedIn = "signed_in"
    /// session.list: the person's sessions.
    case listed
    /// session.revoke: the board ended the session.
    case revoked
    /// The board no longer takes the session the core held, or the core holds none; from
    /// auth.logout, the core forgot it.
    case signedOut = "signed_out"
    /// A 4xx: `http` and `message`, the board's own words.
    case refused
    /// No usable answer: `message` says why.
    case failed
}

/// Ask the service at `base` to mail a sign-in code to `email`.
public enum AuthCode: CoreMethod {
    public static let name = "auth.code"

    public struct Params: Codable, Sendable, Equatable {
        public var base: String
        public var email: String

        public init(base: String, email: String) {
            self.base = base
            self.email = email
        }
    }

    public struct Result: Codable, Sendable, Equatable {
        public var status: SignInStatus
        /// The address the mail comes from, when the board names it.
        public var from: String?
        public var http: Int?
        public var message: String?

        public init(status: SignInStatus, from: String? = nil, http: Int? = nil, message: String? = nil) {
            self.status = status
            self.from = from
            self.http = http
            self.message = message
        }
    }
}

/// Trade the code mailed to `email` for a session at `base`, labelled mac. Its result is
/// secret: it carries the session, once.
public enum AuthVerify: CoreMethod {
    public static let name = "auth.verify"
    public static let resultIsSecret = true
    /// The session the answer carries has no prefix ``CoreMessages/redacted(_:)`` finds: an
    /// answer this app cannot read is never quoted.
    public static let resultHasUnmarkedSecret = true

    public struct Params: Codable, Sendable, Equatable {
        public var base: String
        public var email: String
        /// The six digits the person read in the mail.
        public var code: String

        public init(base: String, email: String, code: String) {
            self.base = base
            self.email = email
            self.code = code
        }
    }

    /// An organization the person belongs to, and their role in it.
    public struct Organization: Codable, Sendable, Equatable, Hashable {
        public enum Role: String, Codable, Sendable, CaseIterable {
            case owner
            case member
        }

        /// The organization's name: the tenant of its boards.
        public var id: String
        public var role: Role

        public init(id: String, role: Role) {
            self.id = id
            self.role = role
        }
    }

    /// How it ended. Printed, in a log line or in a debugger, it never shows the session.
    public struct Result: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
        CustomReflectable
    {
        public var status: SignInStatus
        /// The person's session, when `status` is signed_in.
        public var token: String?
        /// The address the board signed in.
        public var email: String?
        public var organizations: [Organization]?
        public var http: Int?
        public var message: String?

        public init(
            status: SignInStatus, token: String? = nil, email: String? = nil, organizations: [Organization]? = nil,
            http: Int? = nil, message: String? = nil
        ) {
            self.status = status
            self.token = token
            self.email = email
            self.organizations = organizations
            self.http = http
            self.message = message
        }

        public var description: String {
            "auth.verify \(status.rawValue)\(token == nil ? "" : ", session redacted")"
        }

        public var debugDescription: String { "AuthVerify.Result(\(description))" }

        public var customMirror: Mirror {
            Mirror(
                self,
                children: [
                    "status": status.rawValue, "token": token == nil ? "none" : "redacted",
                    "organizations": organizations?.count ?? 0, "http": http ?? 0, "message": message ?? "",
                ])
        }
    }
}

/// A person's session at a service, as the app hands it to the core in session.set.
///
/// The session opens the person's boards for 30 days. It comes from the Keychain and goes
/// to the core alone: printed, in a log line or in a debugger, this value shows the service
/// and never the session.
public struct SessionCredential: Codable, Sendable, Equatable, CustomStringConvertible,
    CustomDebugStringConvertible, CustomReflectable
{
    /// The service's address, such as https://dash.commitcycle.com.
    public var base: String
    public var token: String

    public init(base: String, token: String) {
        self.base = base
        self.token = token
    }

    public var description: String { "a session at \(base)" }
    public var debugDescription: String { "SessionCredential(\(base), session redacted)" }
    public var customMirror: Mirror { Mirror(self, children: ["base": base, "token": "redacted"]) }
}

/// The person's sessions the app holds, one for a service at most: they replace what the
/// core held. Its request is secret: it carries the sessions.
public enum SessionSet: CoreMethod {
    public static let name = "session.set"
    public static let isSecret = true

    public struct Params: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
        CustomReflectable
    {
        public var sessions: [SessionCredential]

        public init(sessions: [SessionCredential]) {
            self.sessions = sessions
        }

        public var description: String { "\(sessions.count) sessions" }
        public var debugDescription: String { "SessionSet.Params(\(sessions.map(\.description)))" }
        public var customMirror: Mirror { Mirror(self, children: ["sessions": sessions.map(\.description)]) }
    }

    public struct Result: Codable, Sendable, Equatable {
        public struct Held: Codable, Sendable, Equatable {
            public var base: String

            public init(base: String) {
                self.base = base
            }
        }

        /// The services the core now holds a session for.
        public var sessions: [Held]

        public init(sessions: [Held]) {
            self.sessions = sessions
        }
    }
}

/// One of the signed-in person's sessions, as session.list names it: never its token.
public struct PersonSession: Codable, Sendable, Equatable, Identifiable {
    /// The twelve characters of the session's hash the board shows.
    public var id: String
    /// What signed in: mac, console, the CLI's label.
    public var label: String?
    public var createdAt: String
    public var expiresAt: String
    public var lastSeenAt: String?
    /// The session this Mac holds.
    public var current: Bool

    public init(
        id: String, label: String? = nil, createdAt: String, expiresAt: String, lastSeenAt: String? = nil,
        current: Bool
    ) {
        self.id = id
        self.label = label
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.lastSeenAt = lastSeenAt
        self.current = current
    }

    enum CodingKeys: String, CodingKey {
        case id, label, current
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case lastSeenAt = "last_seen_at"
    }
}

/// The signed-in person's sessions at `base`.
public enum SessionList: CoreMethod {
    public static let name = "session.list"

    public struct Params: Codable, Sendable, Equatable {
        public var base: String

        public init(base: String) {
            self.base = base
        }
    }

    public struct Result: Codable, Sendable, Equatable {
        public var status: SignInStatus
        public var sessions: [PersonSession]?
        public var http: Int?
        public var message: String?

        public init(status: SignInStatus, sessions: [PersonSession]? = nil, http: Int? = nil, message: String? = nil) {
            self.status = status
            self.sessions = sessions
            self.http = http
            self.message = message
        }
    }
}

/// End another of the person's sessions at `base`, by its id.
public enum SessionRevoke: CoreMethod {
    public static let name = "session.revoke"

    public struct Params: Codable, Sendable, Equatable {
        public var base: String
        public var session: String

        public init(base: String, session: String) {
            self.base = base
            self.session = session
        }
    }

    public struct Result: Codable, Sendable, Equatable {
        public var status: SignInStatus
        public var http: Int?
        public var message: String?

        public init(status: SignInStatus, http: Int? = nil, message: String? = nil) {
            self.status = status
            self.http = http
            self.message = message
        }
    }
}

/// Sign this Mac out at `base`: the core forgets the session and asks the board to end it.
public enum AuthLogout: CoreMethod {
    public static let name = "auth.logout"

    public struct Params: Codable, Sendable, Equatable {
        public var base: String

        public init(base: String) {
            self.base = base
        }
    }

    public typealias Result = SessionRevoke.Result
}

// MARK: - Typed calls

extension CoreCalling {
    /// Asks the service at `base` to mail a code to `email`. The core waits at most 10 s.
    public func authCode(base: String, email: String, timeout: Duration = .seconds(15)) async throws -> AuthCode.Result {
        try await call(AuthCode.self, AuthCode.Params(base: base, email: email), timeout: timeout)
    }

    /// Trades a code for a session. The core waits at most 10 s, and keeps nothing of it.
    public func authVerify(base: String, email: String, code: String, timeout: Duration = .seconds(15)) async throws
        -> AuthVerify.Result
    {
        try await call(AuthVerify.self, AuthVerify.Params(base: base, email: email, code: code), timeout: timeout)
    }

    /// Hands the core the sessions the app holds, which replace what it held.
    @discardableResult
    public func sessionSet(_ sessions: [SessionCredential], timeout: Duration = .seconds(5)) async throws
        -> SessionSet.Result
    {
        try await call(SessionSet.self, SessionSet.Params(sessions: sessions), timeout: timeout)
    }

    /// The signed-in person's sessions at `base`.
    public func sessionList(base: String, timeout: Duration = .seconds(15)) async throws -> SessionList.Result {
        try await call(SessionList.self, SessionList.Params(base: base), timeout: timeout)
    }

    /// Ends another of the person's sessions at `base`.
    public func sessionRevoke(base: String, session: String, timeout: Duration = .seconds(15)) async throws
        -> SessionRevoke.Result
    {
        try await call(SessionRevoke.self, SessionRevoke.Params(base: base, session: session), timeout: timeout)
    }

    /// Signs this Mac out at `base`.
    public func authLogout(base: String, timeout: Duration = .seconds(15)) async throws -> AuthLogout.Result {
        try await call(AuthLogout.self, AuthLogout.Params(base: base), timeout: timeout)
    }
}
