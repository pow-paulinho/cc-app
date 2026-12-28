import Foundation

// A page, as core/PROTOCOL.md describes it under "Pages": what the core read of a task, a
// board's access requests, its zones, its plans or a plan, or of its zones' owners or its
// settings (PageViewOwners.swift), bounded, for the app's read-only pages. The data only,
// with no core: CCCoreLink opens, reads and closes pages (`page.open`, `page.view`,
// `page.close`), and CCStudioModel's presenters draw them.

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
        /// The people who own the board's zones (CC-34).
        case owners
        /// The board's settings (CC-34).
        case settings
        /// The board's GitHub page and its proof queue (CC-36).
        case github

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
            case "owners": self = .owners
            case "settings": self = .settings
            case "github": self = .github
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
            case .owners: try container.encode("owners", forKey: .kind)
            case .settings: try container.encode("settings", forKey: .kind)
            case .github: try container.encode("github", forKey: .kind)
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

    /// One page. What it shows is one of `task`, `requests`, `zones`, `plans`, `plan`,
    /// `owners` or `settings`, once read, by its place; the zone map and its owners also
    /// `zoneOwners` and `tasksRead`.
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
        // The zones' owners and the board's settings (CC-34).
        /// Whether the board could say which owners are members, and the seats.
        public var zoneOwners: ZoneOwners?
        /// Whether the core holds the board's tasks and pending requests: until it does,
        /// nothing on the zone map or its owners' page is live.
        public var tasksRead: Bool?
        public var owners: Rows<Owner>?
        public var settings: Settings?
        /// The board's GitHub page and its proof queue (CC-36).
        public var github: GithubPage?

        public init(
            page: String, board: String, place: Place, state: State, updating: Bool = false, message: String? = nil,
            lastOkAt: String? = nil, task: TaskPage? = nil, requests: Rows<Request>? = nil, zones: Rows<Zone>? = nil,
            plans: Rows<PlanRow>? = nil, plan: Plan? = nil, audit: AuditPage? = nil, recentFiles: RecentFiles? = nil,
            file: FileHistory? = nil, zoneOwners: ZoneOwners? = nil, tasksRead: Bool? = nil, owners: Rows<Owner>? = nil,
            settings: Settings? = nil, github: GithubPage? = nil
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
            self.zoneOwners = zoneOwners
            self.tasksRead = tasksRead
            self.owners = owners
            self.settings = settings
            self.github = github
        }

        enum CodingKeys: String, CodingKey {
            case page, board, place, state, updating, message, task, requests, zones, plans, plan, github
            case lastOkAt = "last_ok_at"
            // CC-33
            case audit, file
            case recentFiles = "recent_files"
            // CC-34
            case zoneOwners = "zone_owners"
            case tasksRead = "tasks_read"
            case owners, settings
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
        // What the board returns for a task beyond the drawer of CC-21 (CC-35).
        public var mode: TaskMode
        public var timeBox: String?
        public var expectedFiles: Rows<String>
        public var triageDraft: Bool
        public var suggestion: Suggestion?
        public var plan: TaskPlan?
        public var proof: Proof?
        public var attention: String?
        public var signals: [BoardView.Signal]
        /// CC-72: how many of its pull requests are open or a draft, as its dossier says: nil for none.
        public var openPrs: Int?
        public var grantDetails: GrantDetails?
        public var related: Related
        /// A Done task's audit records, newest first, once read (CC-33).
        public var audits: Rows<AuditRecord>?
        /// Those records are being read (CC-33).
        public var auditsReading: Bool?
        /// The page was cut to fit the core's line: its oldest history, then its oldest records (CC-33),
        /// then its note's whole text (CC-51), how near it is to the gate (CC-85), rows of what the
        /// board saw (CC-51), and last its oldest mentions (CC-42).
        public var cut: Bool?
        /// CC-38: in Triage and Todo only, what the scoping form needs.
        public var scope: TaskScope?
        /// CC-42: the mentions addressed to it that no acknowledgement discharged; nil from a core before them.
        public var mentions: Mentions?
        /// CC-51: the commit the task left main at, from the dossier's meta.
        public var baseSha: String?
        /// CC-51: the state the task's .md record says, from the dossier's meta.
        public var recordState: String?
        /// CC-51: what the board saw (ReviewPacket.swift); nil from a board, or a core, before the packet.
        public var packet: ReviewPacket?
        /// CC-73: the board's repository on GitHub, `owner/name`, when a pull request links to it
        /// (TaskPageComplete.swift).
        public var repo: String? = nil
        /// CC-73: the open tasks that expect or touched the files it expects; nil from a core before them.
        public var overlaps: Overlaps? = nil
        /// CC-85: in Triage and Todo only, how near the task is to the gate, by the board's own rules
        /// (GateReadiness.swift); nil after the gate, from a core before it, or given up to fit.
        public var readiness: GateReadiness.Readiness? = nil

        public init(
            id: String, title: String, state: String, priority: BoardView.Priority, topics: Rows<String> = .init(rows: []),
            goal: String? = nil, nonGoals: String? = nil, qualityGate: String? = nil, branch: String? = nil,
            owner: String? = nil, requestedBy: String? = nil, planId: String? = nil, planItem: String? = nil,
            createdAt: String? = nil, updatedAt: String? = nil, criteria: Rows<Criterion> = .init(rows: []),
            zones: Rows<TaskZone> = .init(rows: []), grant: BoardView.Grant = .noGrant, files: Rows<File> = .init(rows: []),
            note: Note? = nil, prs: Rows<PullRequest> = .init(rows: []), history: History = .init(rows: [], more: false),
            mode: TaskMode = .standard, timeBox: String? = nil, expectedFiles: Rows<String> = .init(rows: []),
            triageDraft: Bool = false, suggestion: Suggestion? = nil, plan: TaskPlan? = nil, proof: Proof? = nil,
            attention: String? = nil, signals: [BoardView.Signal] = [], openPrs: Int? = nil, grantDetails: GrantDetails? = nil,
            related: Related = .unread,
            audits: Rows<AuditRecord>? = nil, auditsReading: Bool? = nil, cut: Bool? = nil,
            scope: TaskScope? = nil, mentions: Mentions? = nil,
            baseSha: String? = nil, recordState: String? = nil, packet: ReviewPacket? = nil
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
            self.mode = mode
            self.timeBox = timeBox
            self.expectedFiles = expectedFiles
            self.triageDraft = triageDraft
            self.suggestion = suggestion
            self.plan = plan
            self.proof = proof
            self.attention = attention
            self.signals = signals
            self.openPrs = openPrs
            self.grantDetails = grantDetails
            self.related = related
            self.audits = audits
            self.auditsReading = auditsReading
            self.cut = cut
            self.scope = scope
            self.mentions = mentions
            self.baseSha = baseSha
            self.recordState = recordState
            self.packet = packet
        }

        enum CodingKeys: String, CodingKey {
            case id, title, state, priority, topics, goal, branch, owner, criteria, zones, grant, files, note, prs, history
            case mode, suggestion, plan, proof, attention, signals, related
            case openPrs = "open_prs"  // CC-72
            case timeBox = "time_box"
            case expectedFiles = "expected_files"
            case triageDraft = "triage_draft"
            case grantDetails = "grant_details"
            // CC-33
            case audits, cut
            case auditsReading = "audits_reading"
            case scope  // CC-38
            case mentions  // CC-42
            // CC-51
            case packet
            case baseSha = "base_sha"
            case recordState = "record_state"
            case nonGoals = "non_goals"
            case qualityGate = "quality_gate"
            case requestedBy = "requested_by"
            case planId = "plan_id"
            case planItem = "plan_item"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
            case repo, overlaps  // CC-73
            case readiness  // CC-85
        }
    }

    /// A criterion, who checked it and when, and what the hand-in note said of it.
    public struct Criterion: Codable, Sendable, Equatable {
        public var text: String
        public var checkedBy: String?
        public var checkedAt: String?
        public var evidence: String?
        /// The verifier's verdict on it (CC-35).
        public var proof: CriterionProof?
        /// Its place on the board, from 1, when it is not its place in the list: a blank
        /// criterion before it was left out (CC-40). A check names this place.
        public var n: Int?

        public init(
            text: String, checkedBy: String? = nil, checkedAt: String? = nil, evidence: String? = nil, proof: CriterionProof? = nil,
            n: Int? = nil
        ) {
            self.text = text
            self.checkedBy = checkedBy
            self.checkedAt = checkedAt
            self.evidence = evidence
            self.proof = proof
            self.n = n
        }

        enum CodingKeys: String, CodingKey {
            case text, evidence, proof, n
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
        /// The note whole: all it shows when it has none of the headings, and beside its parts
        /// when it has them (CC-51), unless the page gave it up to fit the core's line.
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
        /// Whether GitHub confirmed it, as the console's "not verified" says (CC-35).
        public var verified: Bool?
        /// CC-73: its address is that number's pull request of the board's repository, on
        /// github.com: the page's `repo` and the number make its link.
        public var linked: Bool?

        public init(number: Int, title: String, state: State, verified: Bool? = nil, linked: Bool? = nil) {
            self.number = number
            self.title = title
            self.state = state
            self.verified = verified
            self.linked = linked
        }
    }

    /// A task's events, newest first: its newest page, and the older pages the app asked
    /// for (CC-33), and whether there are more.
    public struct History: Codable, Sendable, Equatable {
        public var rows: [HistoryLine]
        public var more: Bool
        /// CC-73: events newer than these are not listed: the page pages back to the task's
        /// first event, 200 lines at a time, and shows its newest again when asked.
        public var newer: Bool?
        /// An older page is being read (CC-33).
        public var reading: Bool?

        public init(rows: [HistoryLine], more: Bool, newer: Bool? = nil, reading: Bool? = nil) {
            self.rows = rows
            self.more = more
            self.newer = newer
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
        /// The zone's owner, as the zone map names it: whose decision the board takes on the
        /// request from a person (CC-37).
        public var zoneOwner: String?

        public init(
            id: String, taskId: String, taskTitle: String? = nil, zoneId: String, zoneName: String? = nil,
            mode: BoardView.Mode, reason: String, alternative: String = "", requestedBy: String, state: State,
            decidedBy: String? = nil, decidedAt: String? = nil, createdAt: String? = nil, zoneOwner: String? = nil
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
            self.zoneOwner = zoneOwner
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
            case zoneOwner = "zone_owner"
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
        // What is live on it, and its owner (CC-34).
        /// Whether its owner is a member of the organization, as the board says it.
        public var resolution: Resolution
        /// Tasks with write access open on it now.
        public var open: Int
        /// Its requests waiting on the owner.
        public var waiting: Int
        /// The zones its owner answers for, and the requests waiting across them.
        public var ownerZones: Int
        public var ownerWaiting: Int
        /// The tasks that declared it: those with access open first, then those waiting.
        public var declared: Rows<DeclaredTask>

        public init(
            id: String, name: String, risk: BoardView.Risk, owner: String, defaultPolicy: BoardView.Policy, paths: Rows<String>,
            resolution: Resolution = .unknown, open: Int = 0, waiting: Int = 0, ownerZones: Int = 0, ownerWaiting: Int = 0,
            declared: Rows<DeclaredTask> = .init(rows: [])
        ) {
            self.id = id
            self.name = name
            self.risk = risk
            self.owner = owner
            self.defaultPolicy = defaultPolicy
            self.paths = paths
            self.resolution = resolution
            self.open = open
            self.waiting = waiting
            self.ownerZones = ownerZones
            self.ownerWaiting = ownerWaiting
            self.declared = declared
        }

        enum CodingKeys: String, CodingKey {
            case id, name, risk, owner, paths
            case defaultPolicy = "default_policy"
            case resolution, open, waiting, declared
            case ownerZones = "owner_zones"
            case ownerWaiting = "owner_waiting"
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

    /// A plan: its phases in order, each item with its state and its tasks, each phase's exit
    /// criteria and what it leaves for later; what the plan leaves for later; the tasks on
    /// hold; the proposals, open and decided; the revisions and what each did to the work;
    /// the stage gate; and a closed plan's summary (CC-30).
    public struct Plan: Codable, Sendable, Equatable {
        public var id: String
        public var title: String
        public var state: BoardView.PlanState
        public var outcome: Outcome?
        /// The plan's revision: 'r3'.
        public var rev: Int?
        public var stageGate: StageGate
        public var goal: String?
        public var owner: String?
        /// The key of the phase the work is in.
        public var currentPhase: String?
        /// What the person wrote as the plan closed: a closed plan's only.
        public var summary: String?
        public var counts: BoardView.PlanCounts
        /// What the whole plan leaves for later.
        public var notYet: Rows<String>
        public var phases: Rows<Phase>
        public var unplanned: Rows<PlanTask>
        /// The tasks start and renew refuse until a person settles them, and why.
        public var holds: Rows<Hold>
        /// The open proposals, newest first.
        public var proposals: Rows<Proposal>
        /// The decided proposals, newest first.
        public var decided: Rows<DecidedProposal>
        /// The revisions, newest first.
        public var revisions: Rows<Revision>
        /// CC-72: which page of its phases and items this is, while one page does not hold them all.
        public var itemPages: ItemPages?

        public init(
            id: String, title: String, state: BoardView.PlanState, outcome: Outcome? = nil, rev: Int? = nil,
            stageGate: StageGate = .advise, goal: String? = nil, owner: String? = nil, currentPhase: String? = nil,
            summary: String? = nil, counts: BoardView.PlanCounts, notYet: Rows<String> = .init(rows: []), phases: Rows<Phase>,
            unplanned: Rows<PlanTask> = .init(rows: []), holds: Rows<Hold> = .init(rows: []),
            proposals: Rows<Proposal> = .init(rows: []), decided: Rows<DecidedProposal> = .init(rows: []),
            revisions: Rows<Revision> = .init(rows: []), itemPages: ItemPages? = nil
        ) {
            self.id = id
            self.title = title
            self.state = state
            self.outcome = outcome
            self.rev = rev
            self.stageGate = stageGate
            self.goal = goal
            self.owner = owner
            self.currentPhase = currentPhase
            self.summary = summary
            self.counts = counts
            self.notYet = notYet
            self.phases = phases
            self.unplanned = unplanned
            self.holds = holds
            self.proposals = proposals
            self.decided = decided
            self.revisions = revisions
            self.itemPages = itemPages
        }

        enum CodingKeys: String, CodingKey {
            case id, title, state, outcome, rev, goal, owner, summary, counts, phases, unplanned, holds, proposals, decided, revisions
            case stageGate = "stage_gate"
            case currentPhase = "current_phase"
            case notYet = "not_yet"
            case itemPages = "item_pages"  // CC-72
        }
    }

    /// CC-72: a plan's page of its phases and items: which page it is, from 0, of how many,
    /// where its first item is among the plan's, from 0, and how many items the plan lists.
    public struct ItemPages: Codable, Sendable, Equatable {
        public var at: Int
        public var of: Int
        public var from: Int
        public var items: Int

        public init(at: Int, of: Int, from: Int, items: Int) {
            self.at = at
            self.of = of
            self.from = from
            self.items = items
        }
    }

    /// Whether a plan's phases advise their order or enforce it: enforced, a task waits until
    /// the phases before it are complete.
    public enum StageGate: String, Codable, Sendable, CaseIterable {
        case advise, enforce
    }

    public struct Phase: Codable, Sendable, Equatable {
        public var key: String
        public var heading: String
        public var goal: String?
        public var complete: Bool
        /// What a person checks before the phase is complete.
        public var exit: Rows<ExitCriterion>
        /// What the phase leaves for later.
        public var notYet: Rows<String>
        public var items: Rows<Item>

        public init(
            key: String, heading: String, goal: String? = nil, complete: Bool = false, exit: Rows<ExitCriterion> = .init(rows: []),
            notYet: Rows<String> = .init(rows: []), items: Rows<Item>
        ) {
            self.key = key
            self.heading = heading
            self.goal = goal
            self.complete = complete
            self.exit = exit
            self.notYet = notYet
            self.items = items
        }

        enum CodingKeys: String, CodingKey {
            case key, heading, goal, complete, exit, items
            case notYet = "not_yet"
        }
    }

    /// An exit criterion of a phase, and the person who checked it, when.
    public struct ExitCriterion: Codable, Sendable, Equatable {
        public var text: String
        public var checkedBy: String?
        public var checkedAt: String?
        /// CC-39: the board's hash of the criterion's whole text, which a check names it by.
        public var hash: String?

        public init(text: String, checkedBy: String? = nil, checkedAt: String? = nil, hash: String? = nil) {
            self.text = text
            self.checkedBy = checkedBy
            self.checkedAt = checkedAt
            self.hash = hash
        }

        enum CodingKeys: String, CodingKey {
            case text, hash
            case checkedBy = "checked_by"
            case checkedAt = "checked_at"
        }
    }

    /// A task on hold: a change to the plan left its decision for later.
    public struct Hold: Codable, Sendable, Equatable {
        public var taskId: String
        public var title: String
        public var state: String
        /// Why, as the board wrote it.
        public var hold: String

        public init(taskId: String, title: String, state: String, hold: String) {
            self.taskId = taskId
            self.title = title
            self.state = state
            self.hold = hold
        }

        enum CodingKeys: String, CodingKey {
            case title, state, hold
            case taskId = "task_id"
        }
    }

    /// A proposal waiting for a person: what a task's hand-in said it did differently or
    /// beyond the ask, or a note.
    public struct Proposal: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable, CaseIterable {
            case different, beyond, note
        }

        public var n: Int
        public var kind: Kind
        public var taskId: String?
        /// The reference of the item its task is on: 'P-1#5'.
        public var itemRef: String?
        /// Its lines, as the hand-in wrote them.
        public var text: String
        public var author: String?

        public init(n: Int, kind: Kind, taskId: String? = nil, itemRef: String? = nil, text: String, author: String? = nil) {
            self.n = n
            self.kind = kind
            self.taskId = taskId
            self.itemRef = itemRef
            self.text = text
            self.author = author
        }

        enum CodingKeys: String, CodingKey {
            case n, kind, text, author
            case taskId = "task_id"
            case itemRef = "item_ref"
        }
    }

    /// A proposal a person decided, why, and the revision it became.
    public struct DecidedProposal: Codable, Sendable, Equatable {
        public enum State: String, Codable, Sendable, CaseIterable {
            case accepted, rejected
        }

        public var n: Int
        public var state: State
        public var decidedBy: String?
        public var reason: String?
        public var rev: Int?

        public init(n: Int, state: State, decidedBy: String? = nil, reason: String? = nil, rev: Int? = nil) {
            self.n = n
            self.state = state
            self.decidedBy = decidedBy
            self.reason = reason
            self.rev = rev
        }

        enum CodingKeys: String, CodingKey {
            case n, state, reason, rev
            case decidedBy = "decided_by"
        }
    }

    /// A revision of a plan: who made it, when, why, and what it did to each task it touched.
    public struct Revision: Codable, Sendable, Equatable {
        public var rev: Int
        public var author: String?
        public var at: String?
        public var note: String?
        public var impact: Rows<Impact>

        public init(rev: Int, author: String? = nil, at: String? = nil, note: String? = nil, impact: Rows<Impact> = .init(rows: [])) {
            self.rev = rev
            self.author = author
            self.at = at
            self.note = note
            self.impact = impact
        }
    }

    /// What a revision did to one task, and why: its item was removed, or changed.
    public struct Impact: Codable, Sendable, Equatable {
        /// What a change can do to a task (pow/commitcycle apps/api/src/plans.ts, Consequence).
        public enum Consequence: String, Codable, Sendable, CaseIterable {
            case cancel, unplanned, move, rebind, stale, confirm
            case followUp = "follow_up"
            /// Nothing was decided: start and renew of the task wait until it is.
            case deferred = "defer"
        }

        public enum Why: String, Codable, Sendable, CaseIterable {
            case removed, changed
        }

        public var taskId: String
        public var consequence: Consequence
        public var why: Why
        /// The item a moved task went to.
        public var moveTo: String?
        /// The task filed for the difference.
        public var followUp: String?

        public init(taskId: String, consequence: Consequence, why: Why, moveTo: String? = nil, followUp: String? = nil) {
            self.taskId = taskId
            self.consequence = consequence
            self.why = why
            self.moveTo = moveTo
            self.followUp = followUp
        }

        enum CodingKeys: String, CodingKey {
            case consequence, why
            case taskId = "task_id"
            case moveTo = "move_to"
            case followUp = "follow_up"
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

    /// A task filed on an item: `current` when it is bound to the item's text as it reads
    /// now, `unbound` when it was put on the item without a person's confirmation.
    public struct ItemTask: Codable, Sendable, Equatable {
        public var taskId: String
        public var title: String
        public var state: String
        public var current: Bool
        public var unbound: Bool

        public init(taskId: String, title: String, state: String, current: Bool = true, unbound: Bool = false) {
            self.taskId = taskId
            self.title = title
            self.state = state
            self.current = current
            self.unbound = unbound
        }

        enum CodingKeys: String, CodingKey {
            case title, state, current, unbound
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

// MARK: - A task's page, complete (CC-35)

extension PageView {
    /// A task's kind: ordinary work, whose grant alone expires, or a spike with its time box.
    public enum TaskMode: String, Codable, Sendable, CaseIterable {
        case standard, spike
    }

    /// A proof's verdict, on a criterion or as a whole.
    public enum Verdict: String, Codable, Sendable, CaseIterable {
        case pass, fail, unclear
    }

    /// What auto-triage drafted for a task in Triage: nothing is applied until a person chooses it.
    public struct Suggestion: Codable, Sendable, Equatable {
        public var goal: String?
        public var nonGoals: String?
        public var criteria: Rows<String>

        public init(goal: String? = nil, nonGoals: String? = nil, criteria: Rows<String> = .init(rows: [])) {
            self.goal = goal
            self.nonGoals = nonGoals
            self.criteria = criteria
        }

        enum CodingKeys: String, CodingKey {
            case goal, criteria
            case nonGoals = "non_goals"
        }
    }

    /// The plan a task serves: its phase, the item it is on, and its hold.
    public struct TaskPlan: Codable, Sendable, Equatable {
        public struct Item: Codable, Sendable, Equatable {
            public var ref: String
            public var text: String

            public init(ref: String, text: String) {
                self.ref = ref
                self.text = text
            }
        }

        public var id: String
        public var title: String?
        public var state: String?
        public var rev: Int?
        public var phase: String?
        public var item: Item?
        /// The plan changed the item after the task was bound to it.
        public var changed: Bool
        public var hold: String?

        public init(
            id: String, title: String? = nil, state: String? = nil, rev: Int? = nil, phase: String? = nil, item: Item? = nil,
            changed: Bool = false, hold: String? = nil
        ) {
            self.id = id
            self.title = title
            self.state = state
            self.rev = rev
            self.phase = phase
            self.item = item
            self.changed = changed
            self.hold = hold
        }
    }

    /// The verifier's verdict on one criterion, its note, and how many captures it gave.
    public struct CriterionProof: Codable, Sendable, Equatable {
        public var verdict: Verdict
        public var note: String?
        public var captures: Int

        public init(verdict: Verdict, note: String? = nil, captures: Int = 0) {
            self.verdict = verdict
            self.note = note
            self.captures = captures
        }
    }

    /// The verifier's last proof of a task, as a whole.
    public struct Proof: Codable, Sendable, Equatable {
        public var verdict: Verdict
        public var verifier: String?
        public var by: String?
        public var at: String?
        public var summary: String?
        public var captures: Int

        public init(verdict: Verdict, verifier: String? = nil, by: String? = nil, at: String? = nil, summary: String? = nil, captures: Int = 0) {
            self.verdict = verdict
            self.verifier = verifier
            self.by = by
            self.at = at
            self.summary = summary
            self.captures = captures
        }
    }

    /// What a grant says besides its time and its zones: its branch, the worktree that holds
    /// it, who issued it and when.
    public struct GrantDetails: Codable, Sendable, Equatable {
        public struct Holder: Codable, Sendable, Equatable {
            public var path: String
            public var branch: String?

            public init(path: String, branch: String? = nil) {
                self.path = path
                self.branch = branch
            }
        }

        public var branch: String?
        public var holder: Holder?
        public var issuedBy: String?
        public var issuedAt: String?

        public init(branch: String? = nil, holder: Holder? = nil, issuedBy: String? = nil, issuedAt: String? = nil) {
            self.branch = branch
            self.holder = holder
            self.issuedBy = issuedBy
            self.issuedAt = issuedAt
        }

        enum CodingKeys: String, CodingKey {
            case branch, holder
            case issuedBy = "issued_by"
            case issuedAt = "issued_at"
        }
    }

    /// A task the board's search found related, best first.
    public struct RelatedTask: Codable, Sendable, Equatable {
        public enum Via: String, Codable, Sendable, CaseIterable {
            case meaning, files, words
        }

        public var taskId: String
        public var title: String
        public var state: String
        public var why: String?
        public var shared: [String]
        public var via: [Via]

        public init(taskId: String, title: String, state: String, why: String? = nil, shared: [String] = [], via: [Via] = []) {
            self.taskId = taskId
            self.title = title
            self.state = state
            self.why = why
            self.shared = shared
            self.via = via
        }

        enum CodingKeys: String, CodingKey {
            case title, state, why, shared, via
            case taskId = "task_id"
        }
    }

    /// A task page's related tasks: asked once when the page opens.
    public enum Related: Codable, Sendable, Equatable {
        case unread
        case read(Rows<RelatedTask>)
        case failed(String)

        enum CodingKeys: String, CodingKey {
            case state, rows, message
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            switch try container.decode(String.self, forKey: .state) {
            case "unread": self = .unread
            case "read": self = .read(try container.decode(Rows<RelatedTask>.self, forKey: .rows))
            case "failed": self = .failed(try container.decode(String.self, forKey: .message))
            case let state:
                throw DecodingError.dataCorruptedError(forKey: .state, in: container, debugDescription: "related tasks in state \(state)")
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .unread:
                try container.encode("unread", forKey: .state)
            case .read(let rows):
                try container.encode("read", forKey: .state)
                try container.encode(rows, forKey: .rows)
            case .failed(let message):
                try container.encode("failed", forKey: .state)
                try container.encode(message, forKey: .message)
            }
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
        case .owners: "\(board) owners"
        case .settings: "\(board) settings"
        case .github: "\(board) github"
        }
    }
}
