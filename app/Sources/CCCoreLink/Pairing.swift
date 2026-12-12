import Foundation

// Pairing's four methods, as core/PROTOCOL.md describes them under "Pairing". The core
// sends the board its only requests that are not reads for them, POST and DELETE
// /v1/pair, each once, and asks every 2 seconds on its own whether the person typed the
// code; the app learns the outcome by asking, with pair.wait.

/// Ask the board at `base` for a code, which the person types into the console. The core
/// keeps the poll token: no answer carries it.
public enum PairStart: CoreMethod {
    public static let name = "pair.start"

    public struct Params: Codable, Sendable, Equatable {
        /// The board's address, such as https://dash.commitcycle.com.
        public var base: String
        /// What the console's Connect a machine table calls this Mac: at most 80 characters.
        public var label: String

        public init(base: String, label: String) {
            self.base = base
            self.label = label
        }
    }

    public struct Result: Codable, Sendable, Equatable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            /// The board gave a code, and the core asks every 2 seconds whether it was typed.
            case waiting
            /// The board gave no code: `message` says why.
            case failed
        }

        public var status: Status
        /// The core's own name for the pairing, for pair.wait and pair.cancel.
        public var pairing: String?
        /// The code as the board wrote it: XXXX-XXXX.
        public var code: String?
        /// When the code expires: ISO 8601, in UTC, by the board's clock.
        public var expiresAt: String?
        /// Why the board gave no code, fit to show a person.
        public var message: String?

        public init(
            status: Status, pairing: String? = nil, code: String? = nil, expiresAt: String? = nil, message: String? = nil
        ) {
            self.status = status
            self.pairing = pairing
            self.code = code
            self.expiresAt = expiresAt
            self.message = message
        }

        enum CodingKeys: String, CodingKey {
            case status, pairing, code, message
            case expiresAt = "expires_at"
        }
    }
}

/// Wait for a pairing to end. The answer that carries the outcome takes it: the core then
/// forgets the pairing, and its key. Its result is secret: it carries the key.
public enum PairWait: CoreMethod {
    public static let name = "pair.wait"
    public static let resultIsSecret = true

    public struct Params: Codable, Sendable, Equatable {
        public var pairing: String

        public init(pairing: String) {
            self.pairing = pairing
        }
    }

    /// How the pairing ended. Printed, in a log line or in a debugger, it shows the
    /// board and never the key.
    public struct Result: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
        CustomReflectable
    {
        public enum Status: String, Codable, Sendable, CaseIterable {
            /// The board handed over the key, for the board the person chose in the console.
            case paired
            /// The code expired, or the board does not know it: nothing was made.
            case gone
            /// The board made the key, and the answer that carried it never arrived. With
            /// `unconfirmed`, it may have: a poll got no answer the core could read, and the
            /// pairing then ended before the board said whether it had.
            case lost
            /// Something else ended the pairing: `message` says what.
            case failed
            /// pair.cancel, or a newer pair.start, ended it.
            case canceled
        }

        public var pairing: String
        public var status: Status
        public var tenant: String?
        public var repo: String?
        /// The machine key, when `status` is paired.
        public var key: String?
        /// The board's own words, or the core's, fit to show a person.
        public var message: String?
        /// True on a `lost` the board never confirmed: it may have made the key.
        public var unconfirmed: Bool?

        public init(
            pairing: String, status: Status, tenant: String? = nil, repo: String? = nil, key: String? = nil,
            message: String? = nil, unconfirmed: Bool? = nil
        ) {
            self.pairing = pairing
            self.status = status
            self.tenant = tenant
            self.repo = repo
            self.key = key
            self.message = message
            self.unconfirmed = unconfirmed
        }

        public var description: String {
            let board = tenant.flatMap { tenant in repo.map { " for \(tenant)/\($0)" } } ?? ""
            return "pairing \(pairing) \(status.rawValue)\(board)\(key == nil ? "" : ", key redacted")"
        }

        public var debugDescription: String { "PairWait.Result(\(description))" }

        public var customMirror: Mirror {
            Mirror(
                self,
                children: [
                    "pairing": pairing, "status": status.rawValue, "board": "\(tenant ?? "")/\(repo ?? "")",
                    "key": key == nil ? "none" : "redacted", "message": message ?? "", "unconfirmed": unconfirmed == true,
                ])
        }
    }
}

/// Stop a pairing still under way. When a poll is on its way, its answer, which may carry
/// the key, decides how the pairing ends: the core answers once it has. One that ended any
/// way but canceled is left for pair.wait.
public enum PairCancel: CoreMethod {
    public static let name = "pair.cancel"

    public struct Params: Codable, Sendable, Equatable {
        public var pairing: String

        public init(pairing: String) {
            self.pairing = pairing
        }
    }

    public struct Result: Codable, Sendable, Equatable {
        public var pairing: String
        /// True when the pairing ended canceled; false when it ended another way, which
        /// pair.wait gives.
        public var canceled: Bool

        public init(pairing: String, canceled: Bool) {
            self.pairing = pairing
            self.canceled = canceled
        }
    }
}

/// Revoke a machine key: the core sends DELETE /v1/pair with it, once. Its request is
/// secret: it carries the key.
public enum PairRevoke: CoreMethod {
    public static let name = "pair.revoke"
    public static let isSecret = true

    /// Printed, in a log line or in a debugger, this value never shows the key.
    public struct Params: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
        CustomReflectable
    {
        public var base: String
        public var key: String

        public init(base: String, key: String) {
            self.base = base
            self.key = key
        }

        public var description: String { "a key at \(base)" }
        public var debugDescription: String { "PairRevoke.Params(\(base), key redacted)" }
        public var customMirror: Mirror { Mirror(self, children: ["base": base, "key": "redacted"]) }
    }

    public struct Result: Codable, Sendable, Equatable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            /// A 200: the board revoked the key.
            case revoked
            /// A 401: the board holds no such key open, never valid or already revoked.
            case notHeld = "not_held"
            /// Any other answer, or none: the key may still be live.
            case failed
        }

        public var status: Status
        /// The board the key was for, as the board names it, on a 200.
        public var tenant: String?
        public var repo: String?
        public var message: String?

        public init(status: Status, tenant: String? = nil, repo: String? = nil, message: String? = nil) {
            self.status = status
            self.tenant = tenant
            self.repo = repo
            self.message = message
        }
    }
}

// MARK: - Typed calls

extension CoreCalling {
    /// Asks the board at `base` for a code. The core waits at most 10 s for the board.
    public func pairStart(base: String, label: String, timeout: Duration = .seconds(15)) async throws
        -> PairStart.Result
    {
        try await call(PairStart.self, PairStart.Params(base: base, label: label), timeout: timeout)
    }

    /// Waits up to `timeout` for the pairing to end. Throws the core's `timeout` refusal while
    /// it has not: ask again.
    public func pairWait(_ pairing: String, timeout: Duration = .seconds(30)) async throws -> PairWait.Result {
        try await call(PairWait.self, PairWait.Params(pairing: pairing), timeout: timeout)
    }

    /// Stops a pairing still under way. The core waits up to 10 s for a poll on its way.
    public func pairCancel(_ pairing: String, timeout: Duration = .seconds(15)) async throws -> PairCancel.Result {
        try await call(PairCancel.self, PairCancel.Params(pairing: pairing), timeout: timeout)
    }

    /// Revokes a machine key at `base`. The core waits at most 10 s for the board.
    public func pairRevoke(base: String, key: String, timeout: Duration = .seconds(15)) async throws
        -> PairRevoke.Result
    {
        try await call(PairRevoke.self, PairRevoke.Params(base: base, key: key), timeout: timeout)
    }
}
