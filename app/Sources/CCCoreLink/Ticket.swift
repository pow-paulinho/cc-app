import Foundation

// Pairing with an invite ticket (CC-36), as core/PROTOCOL.md describes it under "Pairing
// with an invite ticket": the console mints a ticket for a board a person chooses, and
// shows it as `cycle connect pair_…`; the core collects its key with the route a code's
// poll ends on, and pair.wait and pair.cancel take the pairing from there.

/// Collect the key of an invite ticket the console made. Its request is secret: the ticket
/// is a poll token, which collects a key once.
public enum PairTicket: CoreMethod {
    public static let name = "pair.ticket"
    public static let isSecret = true

    /// Printed, in a log line or in a debugger, this value never shows the ticket.
    public struct Params: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
        CustomReflectable
    {
        /// The board's address, such as https://dash.commitcycle.com.
        public var base: String
        /// `pair_` and its token, as the console wrote it.
        public var ticket: String

        public init(base: String, ticket: String) {
            self.base = base
            self.ticket = ticket
        }

        public var description: String { "a ticket at \(base)" }
        public var debugDescription: String { "PairTicket.Params(\(base), ticket redacted)" }
        public var customMirror: Mirror { Mirror(self, children: ["base": base, "ticket": "redacted"]) }
    }

    public struct Result: Codable, Sendable, Equatable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            /// The core is collecting the key: pair.wait answers how it ends.
            case waiting
            /// It is not: `message` says why.
            case failed
        }

        public var status: Status
        /// The core's own name for the pairing, for pair.wait and pair.cancel.
        public var pairing: String?
        public var message: String?

        public init(status: Status, pairing: String? = nil, message: String? = nil) {
            self.status = status
            self.pairing = pairing
            self.message = message
        }
    }
}

extension CoreCalling {
    /// Hands the core an invite ticket to collect: it answers at once, and pair.wait answers
    /// how the pairing ends.
    public func pairTicket(base: String, ticket: String, timeout: Duration = .seconds(5)) async throws
        -> PairTicket.Result
    {
        try await call(PairTicket.self, PairTicket.Params(base: base, ticket: ticket), timeout: timeout)
    }
}
