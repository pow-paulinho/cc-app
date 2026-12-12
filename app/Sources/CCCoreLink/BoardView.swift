import Foundation

// The board reader's three methods, and a board's view, as core/PROTOCOL.md describes
// them under "The board reader" and "A board's view".

/// Whether a window shows boards. The core reads boards only while one does.
public enum ReaderVisible: CoreMethod {
    public static let name = "reader.visible"

    public struct Params: Codable, Sendable, Equatable {
        public var visible: Bool
        /// The window came forward. True only with `visible`.
        public var forward: Bool?

        public init(visible: Bool, forward: Bool? = nil) {
            self.visible = visible
            self.forward = forward
        }
    }

    public struct Result: Codable, Sendable, Equatable {
        public var visible: Bool

        public init(visible: Bool) {
            self.visible = visible
        }
    }
}

/// Read a board now: ⌘R, or Retry. Never twice within 20 seconds for one board.
public enum BoardRefresh: CoreMethod {
    public static let name = "board.refresh"

    public struct Params: Codable, Sendable, Equatable {
        /// `tenant/repo`.
        public var board: String

        public init(board: String) {
            self.board = board
        }
    }

    public enum Outcome: String, Codable, Sendable, CaseIterable {
        /// A full read started, or one is under way.
        case reading
        /// The board's last full read started within 20 seconds: nothing more is read.
        case tooSoon = "too_soon"
        /// The board is paused until the `until` of its view.
        case paused
        /// The board no longer accepts the key, and is read again once it is paired again.
        case notPaired = "not_paired"
        /// No window shows boards: nothing is read.
        case hidden
    }

    public struct Result: Codable, Sendable, Equatable {
        public var board: String
        public var outcome: Outcome

        public init(board: String, outcome: Outcome) {
            self.board = board
            self.outcome = outcome
        }
    }
}

/// A board's view: what the core read of it, bounded, with a revision that changes when
/// the view changes and only then.
public enum BoardView: CoreMethod {
    public static let name = "board.view"

    public struct Params: Codable, Sendable, Equatable {
        /// `tenant/repo`.
        public var board: String
        /// The revision the app holds: the core then answers without the view if it is current.
        public var revision: String?

        public init(board: String, revision: String? = nil) {
            self.board = board
            self.revision = revision
        }
    }

    /// The board's revision, and its view unless the app holds that revision already.
    public struct Result: Codable, Sendable, Equatable {
        public var board: String
        public var revision: String
        /// The view, when the app does not hold this revision.
        public var view: Snapshot?
        /// True when the app holds this revision already: the answer carries no view.
        public var unchanged: Bool?

        public init(board: String, revision: String, view: Snapshot? = nil, unchanged: Bool? = nil) {
            self.board = board
            self.revision = revision
            self.view = view
            self.unchanged = unchanged
        }
    }

    /// One board's view. A list is nil until it has been read, and then keeps what the
    /// last good read found, whatever the status.
    public struct Snapshot: Codable, Sendable, Equatable {
        /// `tenant/repo`.
        public var board: String
        public var status: Status
        /// Why the board is in this state, fit to show a person.
        public var message: String?
        /// While the board is paused: when the core reads it again. ISO 8601, in UTC.
        public var until: String?
        /// When the last full read that worked ended: how old the lists are.
        public var lastOkAt: String?
        public var counts: Counts?
        public var inProgress: Rows<InProgressTask>?
        public var inReview: Rows<ReviewTask>?
        public var todo: Rows<TodoTask>?
        public var requests: Rows<AccessRequest>?
        public var zones: Rows<Zone>?
        public var plans: Rows<Plan>?

        enum CodingKeys: String, CodingKey {
            case board, status, message, until, counts, todo, requests, zones, plans
            case lastOkAt = "last_ok_at"
            case inProgress = "in_progress"
            case inReview = "in_review"
        }
    }

    /// A board's status, as in ``BoardState/Status``, or updating while a full read is under way.
    public enum Status: String, Codable, Sendable, CaseIterable {
        case unchecked
        case ok
        case updating
        case notPaired = "not_paired"
        case wrongBoard = "wrong_board"
        case rejected
        case tooOld = "too_old"
        case paused
        case outsidePerimeter = "outside_perimeter"
        case unreachable
    }

    /// At most so many rows, and how many were left out.
    public struct Rows<Row: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
        public var rows: [Row]
        public var leftOut: Int

        enum CodingKeys: String, CodingKey {
            case rows
            case leftOut = "left_out"
        }
    }

    /// The number of tasks in each state.
    public struct Counts: Codable, Sendable, Equatable {
        public var triage: Int
        public var todo: Int
        public var inProgress: Int
        public var inReview: Int
        public var done: Int
        public var canceled: Int

        enum CodingKeys: String, CodingKey {
            case triage, todo, done, canceled
            case inProgress = "in_progress"
            case inReview = "in_review"
        }
    }

    public struct InProgressTask: Codable, Sendable, Equatable {
        public var id: String
        public var title: String
        public var planId: String?
        public var planItem: String?
        public var grant: Grant

        enum CodingKeys: String, CodingKey {
            case id, title, grant
            case planId = "plan_id"
            case planItem = "plan_item"
        }
    }

    /// A task's grant: not read yet, none, or its expiry with its zones'.
    public enum Grant: Codable, Sendable, Equatable {
        case unread
        case noGrant
        /// The grant's expiry, and at most four of its zones, soonest to expire first. An
        /// expiry in the past is shown as it is: compare it with the clock.
        case granted(expires: String?, zones: Rows<GrantZone>)

        enum CodingKeys: String, CodingKey {
            case state, expires, zones
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            switch try container.decode(String.self, forKey: .state) {
            case "unread": self = .unread
            case "none": self = .noGrant
            case "granted":
                self = .granted(
                    expires: try container.decodeIfPresent(String.self, forKey: .expires),
                    zones: try container.decode(Rows<GrantZone>.self, forKey: .zones))
            case let state:
                throw DecodingError.dataCorruptedError(
                    forKey: .state, in: container, debugDescription: "a grant in state \(state)")
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .unread:
                try container.encode("unread", forKey: .state)
            case .noGrant:
                try container.encode("none", forKey: .state)
            case .granted(let expires, let zones):
                try container.encode("granted", forKey: .state)
                try container.encodeIfPresent(expires, forKey: .expires)
                try container.encode(zones, forKey: .zones)
            }
        }
    }

    public enum Mode: String, Codable, Sendable, CaseIterable {
        case read, write
    }

    public struct GrantZone: Codable, Sendable, Equatable {
        public var id: String
        public var mode: Mode
        public var expires: String?
    }

    public struct ReviewTask: Codable, Sendable, Equatable {
        public var id: String
        public var title: String
        public var updatedAt: String?

        enum CodingKeys: String, CodingKey {
            case id, title
            case updatedAt = "updated_at"
        }
    }

    public enum Priority: String, Codable, Sendable, CaseIterable {
        case urgent, high, medium, low
        case noPriority = "none"
    }

    public struct TodoTask: Codable, Sendable, Equatable {
        public var id: String
        public var title: String
        public var priority: Priority
        public var createdAt: String?

        enum CodingKeys: String, CodingKey {
            case id, title, priority
            case createdAt = "created_at"
        }
    }

    /// A pending access request, with its task's title and non-goals and its zone's name.
    public struct AccessRequest: Codable, Sendable, Equatable {
        public var id: String
        public var taskId: String
        public var taskTitle: String?
        public var taskNonGoals: String?
        public var zoneId: String
        public var zoneName: String?
        public var mode: Mode
        public var reason: String
        public var alternative: String
        public var requestedBy: String
        public var createdAt: String?

        enum CodingKeys: String, CodingKey {
            case id, mode, reason, alternative
            case taskId = "task_id"
            case taskTitle = "task_title"
            case taskNonGoals = "task_non_goals"
            case zoneId = "zone_id"
            case zoneName = "zone_name"
            case requestedBy = "requested_by"
            case createdAt = "created_at"
        }
    }

    public enum Risk: String, Codable, Sendable, CaseIterable {
        case high, medium, low
    }

    public enum Policy: String, Codable, Sendable, CaseIterable {
        case deny
        case readOnly = "read-only"
        case open
    }

    public struct Zone: Codable, Sendable, Equatable {
        public var id: String
        public var name: String
        public var risk: Risk
        public var owner: String
        public var defaultPolicy: Policy
        public var pathCount: Int

        enum CodingKeys: String, CodingKey {
            case id, name, risk, owner
            case defaultPolicy = "default_policy"
            case pathCount = "path_count"
        }
    }

    public enum PlanState: String, Codable, Sendable, CaseIterable {
        case active, draft, closed
    }

    public struct Plan: Codable, Sendable, Equatable {
        public var id: String
        public var title: String
        public var state: PlanState
        public var counts: PlanCounts
        public var currentPhase: String?

        enum CodingKeys: String, CodingKey {
            case id, title, state, counts
            case currentPhase = "current_phase"
        }
    }

    /// A plan's counts, as the board gives them.
    public struct PlanCounts: Codable, Sendable, Equatable {
        public var unfiled: Int
        public var open: Int
        public var inProgress: Int
        public var inReview: Int
        public var stale: Int
        public var declared: Int
        public var proved: Int
        public var items: Int
        public var unplanned: Int
        public var holds: Int
        public var proposals: Int

        enum CodingKeys: String, CodingKey {
            case unfiled, open, stale, declared, proved, items, unplanned, holds, proposals
            case inProgress = "in_progress"
            case inReview = "in_review"
        }
    }
}
