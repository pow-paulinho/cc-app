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
        // CC-40: moving a task (MoveWrites.swift). With the machine key:
        /// Todo to In Progress, through the gate.
        case taskStart = "task.start"
        /// In Progress to Todo, with why.
        case taskPause = "task.pause"
        /// Triage, Todo or In Progress to Canceled, with why.
        case taskCancel = "task.cancel"
        /// In Progress to In Review, with the note.
        case taskHandIn = "task.hand_in"
        /// The grant's time again, on a board with one member.
        case taskRenew = "task.renew"
        /// In Review back to In Progress, with what has to change.
        case taskSendBack = "task.send_back"
        // And a reviewer's, with the session of the person signed in on this Mac:
        /// A criterion checked, or checked no more.
        case taskCheck = "task.check"
        /// In Review to Done, through the closing gate.
        case taskClose = "task.close"
    }

    /// A decision on an access request, as the board spells it.
    public enum Decision: String, Codable, Sendable, CaseIterable, Hashable {
        case approved, denied
    }

    /// The fields of ``Action/accessDecide``: which request, and the decision.
    public struct DecideFields: Codable, Sendable, Hashable {
        /// The access request's id, as `REQ-7`.
        public var request: String
        public var decision: Decision

        public init(request: String, decision: Decision) {
            self.request = request
            self.decision = decision
        }
    }

    /// An action's typed fields, one case for each action: the action is the case's.
    public enum Fields: Sendable, Hashable {
        case accessDecide(DecideFields)
        // CC-40.
        case move(Move)

        /// The action these fields are of.
        public var action: Action {
            switch self {
            case .accessDecide: .accessDecide
            case .move(let move): move.action
            }
        }
    }

    /// What the app asks the core to send: the board, the action and its fields.
    public struct Params: Codable, Sendable, Hashable {
        /// `tenant/repo`.
        public var board: String
        public var fields: Fields
        /// The action, which its fields say.
        public var action: Action { fields.action }

        public init(board: String, fields: Fields) {
            self.board = board
            self.fields = fields
        }

        /// Approve or deny `request` on `board`.
        public static func decide(board: String, request: String, decision: Decision) -> Params {
            Params(board: board, fields: .accessDecide(DecideFields(request: request, decision: decision)))
        }

        enum CodingKeys: String, CodingKey {
            case board, action, fields
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            board = try container.decode(String.self, forKey: .board)
            let action = try container.decode(Action.self, forKey: .action)
            switch action {
            case .accessDecide: fields = .accessDecide(try container.decode(DecideFields.self, forKey: .fields))
            // CC-40.
            case .taskStart, .taskPause, .taskCancel, .taskHandIn, .taskRenew, .taskSendBack, .taskCheck, .taskClose:
                fields = .move(try Move(action, from: container.superDecoder(forKey: .fields)))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(board, forKey: .board)
            try container.encode(action, forKey: .action)
            switch fields {
            case .accessDecide(let fields): try container.encode(fields, forKey: .fields)
            case .move(let move): try move.encode(to: container.superEncoder(forKey: .fields))
            }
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
        // CC-40: what a move's answer says.
        /// Done: the task a move moved.
        public var task: String?
        /// Done: the branch the grant of a start, a send-back or a renewal binds.
        public var branch: String?
        /// Done: when that grant ends, ISO 8601.
        public var expires: String?
        /// Done: whether the board kept a hand-in's note.
        public var noteKept: Bool?

        public init(
            board: String, action: Action, status: Status, recordedBy: String? = nil, http: Int? = nil, message: String? = nil,
            sent: Bool? = nil, task: String? = nil, branch: String? = nil, expires: String? = nil, noteKept: Bool? = nil
        ) {
            self.board = board
            self.action = action
            self.status = status
            self.recordedBy = recordedBy
            self.http = http
            self.message = message
            self.sent = sent
            self.task = task
            self.branch = branch
            self.expires = expires
            self.noteKept = noteKept
        }

        enum CodingKeys: String, CodingKey {
            case board, action, status, http, message, sent
            case recordedBy = "recorded_by"
            // CC-40.
            case task, branch, expires
            case noteKept = "note_kept"
        }
    }

    /// The most characters of the board's own words a refusal carries: the core's 2,000.
    public static let refusalLength = 2_000
}
