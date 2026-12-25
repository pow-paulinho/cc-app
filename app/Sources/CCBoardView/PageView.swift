import Foundation

// A page, as core/PROTOCOL.md describes it under "Pages": what the core read of a task, a
// board's access requests, its zones, its plans or a plan, bounded, for the app's read-only
// pages. The data only, with no core: CCCoreLink opens, reads and closes pages
// (`page.open`, `page.view`, `page.close`), and CCStudioModel's presenters draw them.

/// A page: what the core read of one place on a board, with a revision that changes when
/// the page changes and only then. CCCoreLink makes this the `page.view` method.
public enum PageView: Sendable {
    public typealias Rows<Row: Codable & Sendable & Equatable> = BoardView.Rows<Row>

    /// What a page is of.
    public enum Place: Codable, Sendable, Hashable {
        case task(String)
        case plan(String)
        case requests
        case zones
        case plans
        /// The audit trail, as its query asks for it (CC-33).
        case audit(AuditQuery)
        /// The files changed most recently, from a page's cursor (CC-33).
        case files(cursor: String?)
        /// One file's or folder's history (CC-33).
        case file(String)

        enum CodingKeys: String, CodingKey {
            case kind, id
            // CC-33: the audit trail's query, a page's cursor and a file's path.
            case q, notable, sort, cursor, path
            case eventKind = "event_kind"
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            switch try container.decode(String.self, forKey: .kind) {
            case "task": self = .task(try container.decode(String.self, forKey: .id))
            case "plan": self = .plan(try container.decode(String.self, forKey: .id))
            case "requests": self = .requests
            case "zones": self = .zones
            case "plans": self = .plans
            case "audit":
                self = .audit(
                    AuditQuery(
                        q: try container.decodeIfPresent(String.self, forKey: .q),
                        eventKind: try container.decodeIfPresent(AuditKind.self, forKey: .eventKind),
                        notable: try container.decodeIfPresent(Bool.self, forKey: .notable),
                        sort: try container.decodeIfPresent(AuditSort.self, forKey: .sort),
                        cursor: try container.decodeIfPresent(String.self, forKey: .cursor)))
            case "files": self = .files(cursor: try container.decodeIfPresent(String.self, forKey: .cursor))
            case "file": self = .file(try container.decode(String.self, forKey: .path))
            case let kind:
                throw DecodingError.dataCorruptedError(forKey: .kind, in: container, debugDescription: "a page of \(kind)")
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .task(let id):
                try container.encode("task", forKey: .kind)
                try container.encode(id, forKey: .id)
            case .plan(let id):
                try container.encode("plan", forKey: .kind)
                try container.encode(id, forKey: .id)
            case .requests: try container.encode("requests", forKey: .kind)
            case .zones: try container.encode("zones", forKey: .kind)
            case .plans: try container.encode("plans", forKey: .kind)
            case .audit(let query):
                try container.encode("audit", forKey: .kind)
                try container.encodeIfPresent(query.q, forKey: .q)
                try container.encodeIfPresent(query.eventKind, forKey: .eventKind)
                try container.encodeIfPresent(query.notable, forKey: .notable)
                try container.encodeIfPresent(query.sort, forKey: .sort)
                try container.encodeIfPresent(query.cursor, forKey: .cursor)
            case .files(let cursor):
                try container.encode("files", forKey: .kind)
                try container.encodeIfPresent(cursor, forKey: .cursor)
            case .file(let path):
                try container.encode("file", forKey: .kind)
                try container.encode(path, forKey: .path)
            }
        }
    }

    /// A page's state.
    public enum State: String, Codable, Sendable, CaseIterable {
        /// Not read yet.
        case loading
        /// The last read worked.
        case content
        /// The board has no such task or plan.
        case notFound = "not_found"
        /// The last read met no answer: the page keeps what the last good read found.
        case unreachable
        /// The board no longer accepts this Mac's key, or the core holds none for it.
        case notPaired = "not_paired"
        /// The board refused the read, or answered in a shape this app cannot read: the
        /// page keeps what the last good read found.
        case refused
    }

    /// One page. What it shows is one of `task`, `requests`, `zones`, `plans` or `plan`,
    /// once read, by its place.
    public struct Snapshot: Codable, Sendable, Equatable {
        /// The core's name for the page.
        public var page: String
        /// `tenant/repo`.
        public var board: String
        public var place: Place
        public var state: State
        /// A read of the page is under way.
        public var updating: Bool
        /// Why the page is in its state, fit to show a person.
        public var message: String?
        /// When the last read that worked ended. ISO 8601, in UTC.
        public var lastOkAt: String?
        public var task: TaskPage?
        public var requests: Rows<Request>?
        public var zones: Rows<Zone>?
        public var plans: Rows<PlanRow>?
        public var plan: Plan?
        /// The audit trail (CC-33).
        public var audit: AuditPage?
        /// The files changed most recently (CC-33).
        public var recentFiles: RecentFiles?
        /// One file's or folder's history (CC-33).
        public var file: FileHistory?

        public init(
            page: String, board: String, place: Place, state: State, updating: Bool = false, message: String? = nil,
            lastOkAt: String? = nil, task: TaskPage? = nil, requests: Rows<Request>? = nil, zones: Rows<Zone>? = nil,
            plans: Rows<PlanRow>? = nil, plan: Plan? = nil, audit: AuditPage? = nil, recentFiles: RecentFiles? = nil,
            file: FileHistory? = nil
        ) {
            self.page = page
            self.board = board
            self.place = place
            self.state = state
            self.updating = updating
            self.message = message
            self.lastOkAt = lastOkAt
            self.task = task
            self.requests = requests
            self.zones = zones
            self.plans = plans
            self.plan = plan
            self.audit = audit
            self.recentFiles = recentFiles
            self.file = file
        }

        enum CodingKeys: String, CodingKey {
            case page, board, place, state, updating, message, task, requests, zones, plans, plan
            case lastOkAt = "last_ok_at"
            // CC-33
            case audit, file
            case recentFiles = "recent_files"
        }
    }

    // MARK: A task

    /// A task as its page shows it: the task, its criteria with the person's checks, its
    /// grant, the files it touched, its hand-in note, its pull requests and its history.
    public struct TaskPage: Codable, Sendable, Equatable {
        public var id: String
        public var title: String
        public var state: String
        public var priority: BoardView.Priority
        public var topics: Rows<String>
        public var goal: String?
        public var nonGoals: String?
        public var qualityGate: String?
        public var branch: String?
        public var owner: String?
        public var requestedBy: String?
        public var planId: String?
        public var planItem: String?
        public var createdAt: String?
        public var updatedAt: String?
        public var criteria: Rows<Criterion>
        public var zones: Rows<TaskZone>
        public var grant: BoardView.Grant
        public var files: Rows<File>
        public var note: Note?
        public var prs: Rows<PullRequest>
        public var history: History
        /// A Done task's audit records, newest first, once read (CC-33).
        public var audits: Rows<AuditRecord>?
        /// Those records are being read (CC-33).
        public var auditsReading: Bool?
        /// The page was cut to fit the core's line: its oldest history, then its oldest records (CC-33).
        public var cut: Bool?

        public init(
            id: String, title: String, state: String, priority: BoardView.Priority, topics: Rows<String> = .init(rows: []),
            goal: String? = nil, nonGoals: String? = nil, qualityGate: String? = nil, branch: String? = nil,
            owner: String? = nil, requestedBy: String? = nil, planId: String? = nil, planItem: String? = nil,
            createdAt: String? = nil, updatedAt: String? = nil, criteria: Rows<Criterion> = .init(rows: []),
            zones: Rows<TaskZone> = .init(rows: []), grant: BoardView.Grant = .noGrant, files: Rows<File> = .init(rows: []),
            note: Note? = nil, prs: Rows<PullRequest> = .init(rows: []), history: History = .init(rows: [], more: false),
            audits: Rows<AuditRecord>? = nil, auditsReading: Bool? = nil, cut: Bool? = nil
        ) {
            self.id = id
            self.title = title
            self.state = state
            self.priority = priority
            self.topics = topics
            self.goal = goal
            self.nonGoals = nonGoals
            self.qualityGate = qualityGate
            self.branch = branch
            self.owner = owner
            self.requestedBy = requestedBy
            self.planId = planId
            self.planItem = planItem
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.criteria = criteria
            self.zones = zones
            self.grant = grant
            self.files = files
            self.note = note
            self.prs = prs
            self.history = history
            self.audits = audits
            self.auditsReading = auditsReading
            self.cut = cut
        }

        enum CodingKeys: String, CodingKey {
            case id, title, state, priority, topics, goal, branch, owner, criteria, zones, grant, files, note, prs, history
            // CC-33
            case audits, cut
            case auditsReading = "audits_reading"
            case nonGoals = "non_goals"
            case qualityGate = "quality_gate"
            case requestedBy = "requested_by"
            case planId = "plan_id"
            case planItem = "plan_item"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
        }
    }

    /// A criterion, who checked it and when, and what the hand-in note said of it.
    public struct Criterion: Codable, Sendable, Equatable {
        public var text: String
        public var checkedBy: String?
        public var checkedAt: String?
        public var evidence: String?

        public init(text: String, checkedBy: String? = nil, checkedAt: String? = nil, evidence: String? = nil) {
            self.text = text
            self.checkedBy = checkedBy
            self.checkedAt = checkedAt
            self.evidence = evidence
        }

        enum CodingKeys: String, CodingKey {
            case text, evidence
            case checkedBy = "checked_by"
            case checkedAt = "checked_at"
        }
    }

    /// A zone a task declared, and how.
    public struct TaskZone: Codable, Sendable, Equatable {
        public var id: String
        public var mode: BoardView.Mode

        public init(id: String, mode: BoardView.Mode) {
            self.id = id
            self.mode = mode
        }
    }

    /// A file a task touched.
    public struct File: Codable, Sendable, Equatable {
        public var path: String
        public var status: String

        public init(path: String, status: String) {
            self.path = path
            self.status = status
        }
    }

    /// A task's hand-in note, or the agent's last reply: by its headings, or whole.
    public struct Note: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable, CaseIterable {
            case handIn = "hand_in"
            case reply
        }

        public var kind: Kind
        public var at: String?
        public var author: String?
        public var parts: [NotePart]
        /// The note whole, when it has none of the headings.
        public var text: String?

        public init(kind: Kind, at: String? = nil, author: String? = nil, parts: [NotePart] = [], text: String? = nil) {
            self.kind = kind
            self.at = at
            self.author = author
            self.parts = parts
            self.text = text
        }
    }

    /// One part of a hand-in note, by its heading.
    public struct NotePart: Codable, Sendable, Equatable {
        public enum Part: String, Codable, Sendable, CaseIterable {
            /// "## Done"
            case done
            /// "## Beyond the ask"
            case beyond
            /// "## Different from the ask"
            case different
            /// "## Verification"
            case verification
            /// "## Review against the ask"
            case review
            /// "## Merge danger"
            case danger
        }

        public var part: Part
        public var items: Rows<String>

        public init(part: Part, items: Rows<String>) {
            self.part = part
            self.items = items
        }
    }

    public struct PullRequest: Codable, Sendable, Equatable {
        public enum State: String, Codable, Sendable, CaseIterable {
            case open, draft, merged, closed
        }

        public var number: Int
        public var title: String
        public var state: State

        public init(number: Int, title: String, state: State) {
            self.number = number
            self.title = title
            self.state = state
        }
    }

    /// A task's events, newest first: its newest page, and the older pages the app asked
    /// for (CC-33), and whether there are more.
    public struct History: Codable, Sendable, Equatable {
        public var rows: [HistoryLine]
        public var more: Bool
        /// The page holds as much history as it can: no older page is read (CC-33).
        public var full: Bool?
        /// An older page is being read (CC-33).
        public var reading: Bool?

        public init(rows: [HistoryLine], more: Bool, full: Bool? = nil, reading: Bool? = nil) {
            self.rows = rows
            self.more = more
            self.full = full
            self.reading = reading
        }
    }

    /// One line of a task's history, as the console words it.
    public struct HistoryLine: Codable, Sendable, Equatable {
        public var at: String?
        public var head: String
        public var note: String?
        public var by: String?

        public init(at: String? = nil, head: String, note: String? = nil, by: String? = nil) {
            self.at = at
            self.head = head
            self.note = note
            self.by = by
        }
    }

    // MARK: The board's lists

    /// An access request, pending or decided.
    public struct Request: Codable, Sendable, Equatable {
        public enum State: String, Codable, Sendable, CaseIterable {
            case pending, approved, denied
        }

        public var id: String
        public var taskId: String
        public var taskTitle: String?
        public var zoneId: String
        public var zoneName: String?
        public var mode: BoardView.Mode
        public var reason: String
        public var alternative: String
        public var requestedBy: String
        public var state: State
        public var decidedBy: String?
        public var decidedAt: String?
        public var createdAt: String?

        public init(
            id: String, taskId: String, taskTitle: String? = nil, zoneId: String, zoneName: String? = nil,
            mode: BoardView.Mode, reason: String, alternative: String = "", requestedBy: String, state: State,
            decidedBy: String? = nil, decidedAt: String? = nil, createdAt: String? = nil
        ) {
            self.id = id
            self.taskId = taskId
            self.taskTitle = taskTitle
            self.zoneId = zoneId
            self.zoneName = zoneName
            self.mode = mode
            self.reason = reason
            self.alternative = alternative
            self.requestedBy = requestedBy
            self.state = state
            self.decidedBy = decidedBy
            self.decidedAt = decidedAt
            self.createdAt = createdAt
        }

        enum CodingKeys: String, CodingKey {
            case id, mode, reason, alternative, state
            case taskId = "task_id"
            case taskTitle = "task_title"
            case zoneId = "zone_id"
            case zoneName = "zone_name"
            case requestedBy = "requested_by"
            case decidedBy = "decided_by"
            case decidedAt = "decided_at"
            case createdAt = "created_at"
        }
    }

    /// A zone of the map, with its paths.
    public struct Zone: Codable, Sendable, Equatable {
        public var id: String
        public var name: String
        public var risk: BoardView.Risk
        public var owner: String
        public var defaultPolicy: BoardView.Policy
        public var paths: Rows<String>

        public init(id: String, name: String, risk: BoardView.Risk, owner: String, defaultPolicy: BoardView.Policy, paths: Rows<String>) {
            self.id = id
            self.name = name
            self.risk = risk
            self.owner = owner
            self.defaultPolicy = defaultPolicy
            self.paths = paths
        }

        enum CodingKeys: String, CodingKey {
            case id, name, risk, owner, paths
            case defaultPolicy = "default_policy"
        }
    }

    /// How a closed plan ended.
    public enum Outcome: String, Codable, Sendable, CaseIterable {
        case achieved, abandoned
    }

    /// A plan in the board's list of plans.
    public struct PlanRow: Codable, Sendable, Equatable {
        public var id: String
        public var title: String
        public var state: BoardView.PlanState
        public var outcome: Outcome?
        public var counts: BoardView.PlanCounts
        public var currentPhase: String?
        public var updatedAt: String?

        public init(
            id: String, title: String, state: BoardView.PlanState, outcome: Outcome? = nil, counts: BoardView.PlanCounts,
            currentPhase: String? = nil, updatedAt: String? = nil
        ) {
            self.id = id
            self.title = title
            self.state = state
            self.outcome = outcome
            self.counts = counts
            self.currentPhase = currentPhase
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case id, title, state, outcome, counts
            case currentPhase = "current_phase"
            case updatedAt = "updated_at"
        }
    }

    // MARK: A plan

    /// A plan: its phases in order, each item with its state and its tasks.
    public struct Plan: Codable, Sendable, Equatable {
        public var id: String
        public var title: String
        public var state: BoardView.PlanState
        public var outcome: Outcome?
        public var goal: String?
        public var owner: String?
        /// The key of the phase the work is in.
        public var currentPhase: String?
        public var counts: BoardView.PlanCounts
        public var phases: Rows<Phase>
        public var unplanned: Rows<PlanTask>

        public init(
            id: String, title: String, state: BoardView.PlanState, outcome: Outcome? = nil, goal: String? = nil,
            owner: String? = nil, currentPhase: String? = nil, counts: BoardView.PlanCounts, phases: Rows<Phase>,
            unplanned: Rows<PlanTask> = .init(rows: [])
        ) {
            self.id = id
            self.title = title
            self.state = state
            self.outcome = outcome
            self.goal = goal
            self.owner = owner
            self.currentPhase = currentPhase
            self.counts = counts
            self.phases = phases
            self.unplanned = unplanned
        }

        enum CodingKeys: String, CodingKey {
            case id, title, state, outcome, goal, owner, counts, phases, unplanned
            case currentPhase = "current_phase"
        }
    }

    public struct Phase: Codable, Sendable, Equatable {
        public var key: String
        public var heading: String
        public var goal: String?
        public var complete: Bool
        public var items: Rows<Item>

        public init(key: String, heading: String, goal: String? = nil, complete: Bool = false, items: Rows<Item>) {
            self.key = key
            self.heading = heading
            self.goal = goal
            self.complete = complete
            self.items = items
        }
    }

    /// An item's state, as the board computes it.
    public enum ItemState: String, Codable, Sendable, CaseIterable {
        case unfiled, open
        case inProgress = "in_progress"
        case inReview = "in_review"
        case stale, declared, proved
    }

    public struct Item: Codable, Sendable, Equatable {
        public var key: String
        public var ref: String?
        public var text: String
        public var state: ItemState
        /// Why the item is in its state.
        public var why: String?
        public var tasks: Rows<ItemTask>

        public init(key: String, ref: String? = nil, text: String, state: ItemState, why: String? = nil, tasks: Rows<ItemTask> = .init(rows: [])) {
            self.key = key
            self.ref = ref
            self.text = text
            self.state = state
            self.why = why
            self.tasks = tasks
        }
    }

    /// A task filed on an item; `current` when it is the item's task now.
    public struct ItemTask: Codable, Sendable, Equatable {
        public var taskId: String
        public var title: String
        public var state: String
        public var current: Bool

        public init(taskId: String, title: String, state: String, current: Bool = true) {
            self.taskId = taskId
            self.title = title
            self.state = state
            self.current = current
        }

        enum CodingKeys: String, CodingKey {
            case title, state, current
            case taskId = "task_id"
        }
    }

    /// A task in the plan that no item names.
    public struct PlanTask: Codable, Sendable, Equatable {
        public var taskId: String
        public var title: String
        public var state: String

        public init(taskId: String, title: String, state: String) {
            self.taskId = taskId
            self.title = title
            self.state = state
        }

        enum CodingKeys: String, CodingKey {
            case title, state
            case taskId = "task_id"
        }
    }
}

/// A page by what it is of: a board, and a place on it. The app keeps a page's last read
/// by it, and the poll opens and reads pages by it.
public struct PageAddress: Hashable, Sendable, CustomStringConvertible {
    /// `tenant/repo`.
    public let board: String
    public let place: PageView.Place

    public init(board: String, place: PageView.Place) {
        self.board = board
        self.place = place
    }

    public var description: String {
        switch place {
        case .task(let id): "\(board) task \(id)"
        case .plan(let id): "\(board) plan \(id)"
        case .requests: "\(board) requests"
        case .zones: "\(board) zones"
        case .plans: "\(board) plans"
        // CC-33: what the page is of, never what it asks for.
        case .audit: "\(board) audit trail"
        case .files: "\(board) recent files"
        case .file: "\(board) a file's history"
        }
    }
}
