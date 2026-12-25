import Foundation

// A write to a board (CC-29), as core/PROTOCOL.md describes it under "Writes": one action of
// a closed list, with its typed fields, never a method or a path. The data only, with no
// core: CCCoreLink makes this the `board.write` method, and only the confirmation a person
// passes behind Touch ID or the Mac's password reaches it (CCStudioModel's WriteConfirmation).

/// board.write: one write a person confirmed, and how it ended. CCCoreLink makes this the
/// `board.write` method.
public enum BoardWrite: Sendable {
    /// The writes the core can send: a closed list, which the core maps to its requests.
    public enum Action: String, Codable, Sendable, CaseIterable, Hashable {
        /// Approve or deny a pending access request, recorded "via mac".
        case accessDecide = "access.decide"
        /// The same, as the person signed in on this Mac, with their session and a time box (CC-37).
        case accessDecidePerson = "access.decide.person"

        /// The credential the core sends the action's request with, as its action table names it.
        public var credential: Credential {
            switch self {
            case .accessDecide: .machine
            case .accessDecidePerson: .person
            }
        }
    }

    /// The credential a write's request carries (CC-37): the board's machine key, or the session
    /// of the person signed in on this Mac.
    public enum Credential: String, Sendable, CaseIterable, Hashable {
        case machine, person
    }

    /// How long an approval made as a person opens the zone for (CC-37): 1, 4 or 8 hours, or
    /// until the task closes.
    public enum TimeBox: String, Codable, Sendable, CaseIterable, Hashable {
        case oneHour = "1h"
        case fourHours = "4h"
        case eightHours = "8h"
        case untilClose = "close"
    }

    /// A decision on an access request, as the board spells it.
    public enum Decision: String, Codable, Sendable, CaseIterable, Hashable {
        case approved, denied
    }

    /// The fields of ``Action/accessDecide``: which request, and the decision; and of
    /// ``Action/accessDecidePerson``, with the time box too.
    public struct Fields: Codable, Sendable, Hashable {
        /// The access request's id, as `REQ-7`.
        public var request: String
        public var decision: Decision
        /// ``Action/accessDecidePerson`` only: how long an approval opens the zone for.
        public var timeBox: TimeBox?

        public init(request: String, decision: Decision, timeBox: TimeBox? = nil) {
            self.request = request
            self.decision = decision
            self.timeBox = timeBox
        }

        enum CodingKeys: String, CodingKey {
            case request, decision
            case timeBox = "time_box"
        }
    }

    /// What the app asks the core to send: the board, the action and its fields.
    public struct Params: Codable, Sendable, Hashable {
        /// `tenant/repo`.
        public var board: String
        public var action: Action
        public var fields: Fields

        public init(board: String, action: Action, fields: Fields) {
            self.board = board
            self.action = action
            self.fields = fields
        }

        /// Approve or deny `request` on `board`.
        public static func decide(board: String, request: String, decision: Decision) -> Params {
            Params(board: board, action: .accessDecide, fields: Fields(request: request, decision: decision))
        }

        /// Approve or deny `request` on `board` as the signed-in person, an approval for `timeBox` (CC-37).
        public static func decideAsPerson(board: String, request: String, decision: Decision, timeBox: TimeBox) -> Params {
            Params(
                board: board, action: .accessDecidePerson,
                fields: Fields(request: request, decision: decision, timeBox: timeBox))
        }
    }

    /// How a write ended, as the core answers it.
    public struct Answer: Codable, Sendable, Equatable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            /// The board did it.
            case done
            /// The board refused it, in its own words.
            case refused
            /// No usable answer: `sent` says whether it left the Mac.
            case failed
        }

        public var board: String
        public var action: Action
        public var status: Status
        /// Done: the name the board recorded, when its answer said one.
        public var recordedBy: String?
        /// Refused: the board's HTTP status, a 4xx.
        public var http: Int?
        /// Refused: the board's own words, whole. Failed: the core's.
        public var message: String?
        /// Failed: whether the request left the Mac, so that the board may have done it.
        public var sent: Bool?

        public init(
            board: String, action: Action, status: Status, recordedBy: String? = nil, http: Int? = nil, message: String? = nil,
            sent: Bool? = nil
        ) {
            self.board = board
            self.action = action
            self.status = status
            self.recordedBy = recordedBy
            self.http = http
            self.message = message
            self.sent = sent
        }

        enum CodingKeys: String, CodingKey {
            case board, action, status, http, message, sent
            case recordedBy = "recorded_by"
        }
    }

    /// The most characters of the board's own words a refusal carries: the core's 2,000.
    public static let refusalLength = 2_000
}
