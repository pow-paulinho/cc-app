import Foundation

// A board's view, as core/PROTOCOL.md describes it under "A board's view": what the core
// read of a board, bounded. The data only, with no core: CCCoreLink asks the core for it
// (`board.view`), and CCStudioModel's presenters, which link no core, draw it.

/// A board's view: what the core read of it, bounded, with a revision that changes when
/// the view changes and only then. CCCoreLink makes this the `board.view` method.
public enum BoardView: Sendable {
    /// How many rows the room asks the core for in each of its two lists that grow, the tasks
    /// In Progress and the tasks In Review: nil for the core's first 30 (PROTOCOL.md, "A
    /// board's view", `in_progress_rows` and `in_review_rows`).
    public struct ListRows: Hashable, Sendable {
        public var inProgress: Int?
        public var inReview: Int?

        public init(inProgress: Int? = nil, inReview: Int? = nil) {
            self.inProgress = inProgress
            self.inReview = inReview
        }
    }

    /// The two lists of a room that "Show 30 more" grows, each on its own.
    public enum GrowingList: String, Hashable, Sendable, CaseIterable {
        case inProgress
        case inReview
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
        /// What happened on the board, from its own events the core read in the feed it
        /// follows (CC-32): newest first. Absent until the core has followed the feed once.
        public var events: Rows<Event>?

        public init(
            board: String, status: Status, message: String? = nil, until: String? = nil, lastOkAt: String? = nil,
            counts: Counts? = nil, inProgress: Rows<InProgressTask>? = nil, inReview: Rows<ReviewTask>? = nil,
            todo: Rows<TodoTask>? = nil, requests: Rows<AccessRequest>? = nil, zones: Rows<Zone>? = nil,
            plans: Rows<Plan>? = nil, events: Rows<Event>? = nil
        ) {
            self.board = board
            self.status = status
            self.message = message
            self.until = until
            self.lastOkAt = lastOkAt
            self.counts = counts
            self.inProgress = inProgress
            self.inReview = inReview
            self.todo = todo
            self.requests = requests
            self.zones = zones
            self.plans = plans
            self.events = events
        }

        enum CodingKeys: String, CodingKey {
            case board, status, message, until, counts, todo, requests, zones, plans, events
            case lastOkAt = "last_ok_at"
            case inProgress = "in_progress"
            case inReview = "in_review"
        }
    }

    /// A board's status, as in the core's `boards.status`, or updating while a full read
    /// is under way.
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

    /// At most so many rows, and how many were left out. The lists notifications read, the
    /// tasks In Progress and In Review and the access requests, carry the ids of the rows
    /// they left out too, in the list's order, at most 100 (CC-7).
    public struct Rows<Row: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
        public var rows: [Row]
        public var leftOut: Int
        /// The ids of the rows left out, in order, at most 100: nil when none was left out,
        /// and for a list that carries none.
        public var leftOutIds: [String]?
        /// CC-72: on a list shown a page at a time, how many of its rows come before this page's
        /// first; nil on its first page, and for a list that is not paged. `leftOut` counts the
        /// rows before it too. The task page's files, related tasks and overlaps, and a file's
        /// tasks, carry it the same way (CC-73).
        public var from: Int?
        /// CC-72: on the access requests' page, how many of every request wait on a decision,
        /// whatever page this is; nil for any other list.
        public var pending: Int?

        public init(rows: [Row], leftOut: Int = 0, leftOutIds: [String]? = nil, from: Int? = nil, pending: Int? = nil) {
            self.rows = rows
            self.leftOut = leftOut
            self.leftOutIds = leftOutIds
            self.from = from
            self.pending = pending
        }

        /// Every row the board holds: those here, and those left out.
        public var total: Int { rows.count + leftOut }

        /// Whether the list names every row the board holds: those here, and an id for each
        /// one left out.
        public var namesEveryRow: Bool { (leftOutIds?.count ?? 0) >= leftOut }

        enum CodingKeys: String, CodingKey {
            case rows
            case leftOut = "left_out"
            case leftOutIds = "left_out_ids"
            case from, pending  // CC-72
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

        public init(triage: Int, todo: Int, inProgress: Int, inReview: Int, done: Int, canceled: Int) {
            self.triage = triage
            self.todo = todo
            self.inProgress = inProgress
            self.inReview = inReview
            self.done = done
            self.canceled = canceled
        }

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
        /// CC-72: the console's card flags GET task-facts gives it, when it has any.
        public var signals: [Signal]?
        /// CC-72: how many of its pull requests are open or a draft: nil for none.
        public var openPrs: Int?

        public init(
            id: String, title: String, planId: String? = nil, planItem: String? = nil, grant: Grant, signals: [Signal]? = nil,
            openPrs: Int? = nil
        ) {
            self.id = id
            self.title = title
            self.planId = planId
            self.planItem = planItem
            self.grant = grant
            self.signals = signals
            self.openPrs = openPrs
        }

        enum CodingKeys: String, CodingKey {
            case id, title, grant
            case planId = "plan_id"
            case planItem = "plan_item"
            case signals  // CC-72
            case openPrs = "open_prs"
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

        public init(id: String, mode: Mode, expires: String? = nil) {
            self.id = id
            self.mode = mode
            self.expires = expires
        }
    }

    public struct ReviewTask: Codable, Sendable, Equatable {
        public var id: String
        public var title: String
        public var updatedAt: String?
        /// The review signals GET task-facts gives it (CC-35), when it has any.
        public var signals: [Signal]?
        /// CC-72: how many of its pull requests are open or a draft: nil for none.
        public var openPrs: Int?

        public init(id: String, title: String, updatedAt: String? = nil, signals: [Signal]? = nil, openPrs: Int? = nil) {
            self.id = id
            self.title = title
            self.updatedAt = updatedAt
            self.signals = signals
            self.openPrs = openPrs
        }

        enum CodingKeys: String, CodingKey {
            case id, title, signals
            case updatedAt = "updated_at"
            case openPrs = "open_prs"  // CC-72
        }
    }

    /// A task's signal, as the console's board flags it from GET task-facts (CC-35): every
    /// pull request merged, a merge the closing gate refused, no pull request 14 days into
    /// review, each a task In Review's; and, in any state, its .md record saying another
    /// state than the board's (CC-72).
    public enum Signal: String, Codable, Sendable, CaseIterable {
        case merged, attention
        case noPR = "no_pr"
        case diverges  // CC-72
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

        public init(id: String, title: String, priority: Priority, createdAt: String? = nil) {
            self.id = id
            self.title = title
            self.priority = priority
            self.createdAt = createdAt
        }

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

        public init(
            id: String, taskId: String, taskTitle: String? = nil, taskNonGoals: String? = nil, zoneId: String,
            zoneName: String? = nil, mode: Mode, reason: String, alternative: String, requestedBy: String,
            createdAt: String? = nil
        ) {
            self.id = id
            self.taskId = taskId
            self.taskTitle = taskTitle
            self.taskNonGoals = taskNonGoals
            self.zoneId = zoneId
            self.zoneName = zoneName
            self.mode = mode
            self.reason = reason
            self.alternative = alternative
            self.requestedBy = requestedBy
            self.createdAt = createdAt
        }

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

        public init(id: String, name: String, risk: Risk, owner: String, defaultPolicy: Policy, pathCount: Int) {
            self.id = id
            self.name = name
            self.risk = risk
            self.owner = owner
            self.defaultPolicy = defaultPolicy
            self.pathCount = pathCount
        }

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

        public init(id: String, title: String, state: PlanState, counts: PlanCounts, currentPhase: String? = nil) {
            self.id = id
            self.title = title
            self.state = state
            self.counts = counts
            self.currentPhase = currentPhase
        }

        enum CodingKeys: String, CodingKey {
            case id, title, state, counts
            case currentPhase = "current_phase"
        }
    }

    /// What happened on the board, from one of its own events (CC-32): when the board wrote it,
    /// what happened, the task it names, and for a decision the zone's name and the mode.
    public struct Event: Codable, Sendable, Equatable {
        /// When the board wrote the event, as it wrote it. ISO 8601, in UTC.
        public var t: String
        public var kind: EventKind
        public var taskId: String
        public var taskTitle: String?
        public var zoneName: String?
        public var mode: Mode?

        public init(t: String, kind: EventKind, taskId: String, taskTitle: String? = nil, zoneName: String? = nil, mode: Mode? = nil) {
            self.t = t
            self.kind = kind
            self.taskId = taskId
            self.taskTitle = taskTitle
            self.zoneName = zoneName
            self.mode = mode
        }

        enum CodingKeys: String, CodingKey {
            case t, kind, mode
            case taskId = "task_id"
            case taskTitle = "task_title"
            case zoneName = "zone_name"
        }
    }

    /// What one of the board's own events says happened (CC-32).
    public enum EventKind: String, Codable, Sendable, CaseIterable {
        /// An access request was approved.
        case approved
        /// An access request was denied.
        case denied
        /// A task in review was closed: In Review → Done.
        case closed
        /// A task in review was sent back: In Review → In Progress.
        case sentBack = "sent_back"
        /// A task in progress was paused: In Progress → Todo.
        case paused
        /// A task was canceled.
        case canceled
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

        public init(
            unfiled: Int, open: Int, inProgress: Int, inReview: Int, stale: Int, declared: Int, proved: Int, items: Int,
            unplanned: Int, holds: Int, proposals: Int
        ) {
            self.unfiled = unfiled
            self.open = open
            self.inProgress = inProgress
            self.inReview = inReview
            self.stale = stale
            self.declared = declared
            self.proved = proved
            self.items = items
            self.unplanned = unplanned
            self.holds = holds
            self.proposals = proposals
        }

        enum CodingKeys: String, CodingKey {
            case unfiled, open, stale, declared, proved, items, unplanned, holds, proposals
            case inProgress = "in_progress"
            case inReview = "in_review"
        }
    }
}

/// CC-73: a list hashes when its rows do, as the overlaps a write's answer names are kept.
extension BoardView.Rows: Hashable where Row: Hashable {}
