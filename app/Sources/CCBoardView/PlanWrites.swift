import Foundation

// The writes of plans (CC-39), as core/PROTOCOL.md describes them under "Writes", "Plans":
// each an action of the core's closed list with its typed fields, never a method or a path;
// a change's preview, which the board writes nothing for; and a plan's body whole, for a
// person to change. The data only, with no core: CCCoreLink makes these the `board.write`,
// `board.preview` and `plan.body` methods.
//
// Every text here is what the person wrote, sent as it is: the app writes no plan text.

/// A plan write's fields, one case for each action of plans.
public enum PlanFields: Sendable, Hashable {
    // With the machine key.
    case create(PlanCreate)
    case change(PlanChange)
    case propose(PlanPropose)
    case link(PlanLink)
    case unlink(PlanTaskRef)
    // A person's, with the session of the person signed in on this Mac.
    case changePerson(PlanChange)
    case activate(PlanActivate)
    case close(PlanClose)
    case exit(PlanExit)
    case decide(PlanDecide)
    case confirm(PlanTaskRef)
    case linkPerson(PlanLink)
    case unlinkPerson(PlanTaskRef)

    /// The action these fields are of.
    public var action: BoardWrite.Action {
        switch self {
        case .create: .planCreate
        case .change: .planChange
        case .propose: .planPropose
        case .link: .planLink
        case .unlink: .planUnlink
        case .changePerson: .planChangePerson
        case .activate: .planActivate
        case .close: .planClose
        case .exit: .planExit
        case .decide: .planDecide
        case .confirm: .planConfirm
        case .linkPerson: .planLinkPerson
        case .unlinkPerson: .planUnlinkPerson
        }
    }

    /// Whether the write is a person's: sent with the session of the person signed in on this
    /// Mac, never with the machine key.
    public var isPerson: Bool {
        switch self {
        case .create, .change, .propose, .link, .unlink: false
        case .changePerson, .activate, .close, .exit, .decide, .confirm, .linkPerson, .unlinkPerson: true
        }
    }

    /// The fields of `action`, as the core's message carries them.
    static func decode(_ action: BoardWrite.Action, from decoder: any Decoder) throws -> PlanFields {
        switch action {
        case .planCreate: .create(try PlanCreate(from: decoder))
        case .planChange: .change(try PlanChange(from: decoder))
        case .planPropose: .propose(try PlanPropose(from: decoder))
        case .planLink: .link(try PlanLink(from: decoder))
        case .planUnlink: .unlink(try PlanTaskRef(from: decoder))
        case .planChangePerson: .changePerson(try PlanChange(from: decoder))
        case .planActivate: .activate(try PlanActivate(from: decoder))
        case .planClose: .close(try PlanClose(from: decoder))
        case .planExit: .exit(try PlanExit(from: decoder))
        case .planDecide: .decide(try PlanDecide(from: decoder))
        case .planConfirm: .confirm(try PlanTaskRef(from: decoder))
        case .planLinkPerson: .linkPerson(try PlanLink(from: decoder))
        case .planUnlinkPerson: .unlinkPerson(try PlanTaskRef(from: decoder))
        case .accessDecide, .taskCreate, .taskFile, .taskScope, .taskTodo, .taskInterview, .accessRequest, .accessDecidePerson, .taskStart,
            .taskPause, .taskCancel, .taskHandIn, .taskRenew, .taskSendBack, .taskCheck, .taskClose,
            // CC-74: a task's writes as the person.
            .taskAmend, .taskCancelPerson,
            // CC-41: an owner's administration has fields of its own (BoardWrite.AdminFields).
            .settingsMode, .settingsFailurePolicy, .settingsPrPolicy, .settingsProof, .zonesEdit, .memberAdd, .memberRole, .memberRemove,
            .machineRevoke, .pairApprove, .pairInvite, .pairConnector:
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "\(action.rawValue) is not a plan's write"))
        }
    }

    func encode(to encoder: any Encoder) throws {
        switch self {
        case .create(let fields): try fields.encode(to: encoder)
        case .change(let fields), .changePerson(let fields): try fields.encode(to: encoder)
        case .propose(let fields): try fields.encode(to: encoder)
        case .link(let fields), .linkPerson(let fields): try fields.encode(to: encoder)
        case .unlink(let fields), .confirm(let fields), .unlinkPerson(let fields): try fields.encode(to: encoder)
        case .activate(let fields): try fields.encode(to: encoder)
        case .close(let fields): try fields.encode(to: encoder)
        case .exit(let fields): try fields.encode(to: encoder)
        case .decide(let fields): try fields.encode(to: encoder)
        }
    }
}

extension BoardWrite.Params {
    /// A plan's write on `board`.
    public static func plan(board: String, _ fields: PlanFields) -> BoardWrite.Params {
        BoardWrite.Params(board: board, fields: .plan(fields))
    }
}

/// The board's limits on what a plan holds, which the core checks again and never cuts by:
/// a write past one is not sent.
public enum PlanLimits {
    public static let title = 200
    public static let goal = 4_000
    /// An item, an exit criterion, a line of not yet.
    public static let text = 600
    public static let phases = 30
    public static let itemsPerPhase = 100
    public static let items = 300
    public static let exitPerPhase = 30
    public static let notYetPerPhase = 30
    /// A note, a proposal, a summary, a reason.
    public static let note = 2_000
    public static let markdown = 200_000
}

/// plan.create: a new plan from the Markdown the person wrote, a draft until a person activates it.
public struct PlanCreate: Codable, Sendable, Hashable {
    public var markdown: String
    /// Nil: the board takes the first heading.
    public var title: String?

    public init(markdown: String, title: String? = nil) {
        self.markdown = markdown
        self.title = title
    }
}

/// A plan's body as the board takes a change and as plan.body gives it: its goal, whether its
/// phases advise or enforce their order, what the whole plan leaves for later, and its phases.
/// In a change, a phase or an item without a key is new.
public struct PlanBody: Codable, Sendable, Hashable {
    public struct Item: Codable, Sendable, Hashable {
        public var key: String?
        public var text: String
        public var consumer: String?

        public init(key: String? = nil, text: String, consumer: String? = nil) {
            self.key = key
            self.text = text
            self.consumer = consumer
        }
    }

    public struct Phase: Codable, Sendable, Hashable {
        public var key: String?
        public var title: String
        public var goal: String?
        public var exit: [String]
        public var notYet: [String]
        public var items: [Item]

        public init(key: String? = nil, title: String, goal: String? = nil, exit: [String] = [], notYet: [String] = [], items: [Item] = []) {
            self.key = key
            self.title = title
            self.goal = goal
            self.exit = exit
            self.notYet = notYet
            self.items = items
        }

        enum CodingKeys: String, CodingKey {
            case key, title, goal, exit, items
            case notYet = "not_yet"
        }
    }

    public var goal: String?
    public var stageGate: PageView.StageGate
    public var notYet: [String]
    public var phases: [Phase]

    public init(goal: String? = nil, stageGate: PageView.StageGate = .advise, notYet: [String] = [], phases: [Phase]) {
        self.goal = goal
        self.stageGate = stageGate
        self.notYet = notYet
        self.phases = phases
    }

    enum CodingKeys: String, CodingKey {
        case goal, phases
        case stageGate = "stage_gate"
        case notYet = "not_yet"
    }
}

/// What a person chose for one task a change touches: a task not named takes the board's default.
public struct PlanDecision: Codable, Sendable, Hashable {
    public var task: String
    public var consequence: PageView.Impact.Consequence
    /// The item a move goes to; only a move names one.
    public var to: String?

    public init(task: String, consequence: PageView.Impact.Consequence, to: String? = nil) {
        self.task = task
        self.consequence = consequence
        self.to = to
    }

    enum CodingKeys: String, CodingKey {
        case task, to
        case consequence = "do"
    }
}

/// plan.change and plan.change.person: a change against the revision the person read.
public struct PlanChange: Codable, Sendable, Hashable {
    public var plan: String
    public var baseRev: Int
    public var title: String
    public var body: PlanBody
    /// Why, kept on the revision and on any task it cancels.
    public var note: String?
    /// A person's change only: what they chose for each task it touches.
    public var decisions: [PlanDecision]?

    public init(plan: String, baseRev: Int, title: String, body: PlanBody, note: String? = nil, decisions: [PlanDecision]? = nil) {
        self.plan = plan
        self.baseRev = baseRev
        self.title = title
        self.body = body
        self.note = note
        self.decisions = decisions
    }

    enum CodingKeys: String, CodingKey {
        case plan, title, body, note, decisions
        case baseRev = "base_rev"
    }
}

/// plan.propose: a proposal, in the person's words.
public struct PlanPropose: Codable, Sendable, Hashable {
    public var plan: String
    public var text: String

    public init(plan: String, text: String) {
        self.plan = plan
        self.text = text
    }
}

/// plan.link and plan.link.person: a task put on an item, or on the plan when `item` is nil.
public struct PlanLink: Codable, Sendable, Hashable {
    public var task: String
    public var plan: String
    public var item: String?

    public init(task: String, plan: String, item: String? = nil) {
        self.task = task
        self.plan = plan
        self.item = item
    }
}

/// A plan write that names a task alone: plan.unlink, plan.confirm, plan.unlink.person.
public struct PlanTaskRef: Codable, Sendable, Hashable {
    public var task: String

    public init(task: String) {
        self.task = task
    }
}

/// plan.activate: a draft made the plan, as the revision the person read.
public struct PlanActivate: Codable, Sendable, Hashable {
    public var plan: String
    public var baseRev: Int

    public init(plan: String, baseRev: Int) {
        self.plan = plan
        self.baseRev = baseRev
    }

    enum CodingKeys: String, CodingKey {
        case plan
        case baseRev = "base_rev"
    }
}

/// plan.close: the plan closed, with what the person wrote of it.
public struct PlanClose: Codable, Sendable, Hashable {
    public enum Outcome: String, Codable, Sendable, CaseIterable, Hashable {
        case achieved, abandoned
    }

    public var plan: String
    public var outcome: Outcome
    public var summary: String?

    public init(plan: String, outcome: Outcome, summary: String? = nil) {
        self.plan = plan
        self.outcome = outcome
        self.summary = summary
    }
}

/// plan.exit: an exit criterion of a phase checked, or checked no more, named by its hash.
public struct PlanExit: Codable, Sendable, Hashable {
    public var plan: String
    public var phase: String
    public var hash: String
    public var checked: Bool

    public init(plan: String, phase: String, hash: String, checked: Bool) {
        self.plan = plan
        self.phase = phase
        self.hash = hash
        self.checked = checked
    }
}

/// plan.decide: a proposal accepted, or rejected with why.
public struct PlanDecide: Codable, Sendable, Hashable {
    public enum Decision: String, Codable, Sendable, CaseIterable, Hashable {
        case accept, reject
    }

    public var plan: String
    public var proposal: Int
    public var decision: Decision
    /// Why not: a rejection needs one, which the agent that proposed it reads.
    public var reason: String?

    public init(plan: String, proposal: Int, decision: Decision, reason: String? = nil) {
        self.plan = plan
        self.proposal = proposal
        self.decision = decision
        self.reason = reason
    }
}

/// A task whose consequence of a change could not land, in the board's words.
public struct PlanFailure: Codable, Sendable, Equatable, Hashable {
    public var taskId: String
    public var message: String

    public init(taskId: String, message: String) {
        self.taskId = taskId
        self.message = message
    }

    enum CodingKeys: String, CodingKey {
        case message
        case taskId = "task_id"
    }
}

/// board.preview: what a change to a plan would do, which the board answers and writes
/// nothing for. CCCoreLink makes this the `board.preview` method.
public enum BoardPreview: Sendable {
    /// The changes the board previews: a draft's, with the machine key, or a person's.
    public enum Action: String, Codable, Sendable, CaseIterable, Hashable {
        case planChange = "plan.change"
        case planChangePerson = "plan.change.person"
    }

    /// The change previewed: the plan, the revision it was made against, the title and the body.
    public struct Fields: Codable, Sendable, Hashable {
        public var plan: String
        public var baseRev: Int
        public var title: String
        public var body: PlanBody

        public init(plan: String, baseRev: Int, title: String, body: PlanBody) {
            self.plan = plan
            self.baseRev = baseRev
            self.title = title
            self.body = body
        }

        enum CodingKeys: String, CodingKey {
            case plan, title, body
            case baseRev = "base_rev"
        }
    }

    public struct Params: Codable, Sendable, Equatable {
        public var board: String
        public var action: Action
        public var fields: Fields

        public init(board: String, action: Action, fields: Fields) {
            self.board = board
            self.action = action
            self.fields = fields
        }
    }

    /// One line of what a change does to the plan.
    public struct Change: Codable, Sendable, Equatable, Hashable {
        public enum What: String, Codable, Sendable, CaseIterable {
            case title, goal
            case stageGate = "stage_gate"
            case itemAdded = "item_added"
            case itemRemoved = "item_removed"
            case itemChanged = "item_changed"
            case itemMoved = "item_moved"
            case phaseAdded = "phase_added"
            case phaseRemoved = "phase_removed"
            case phaseRenamed = "phase_renamed"
            case exitAdded = "exit_added"
            case exitRemoved = "exit_removed"
            case notYetAdded = "not_yet_added"
            case notYetRemoved = "not_yet_removed"
            case planNotYetAdded = "plan_not_yet_added"
            case planNotYetRemoved = "plan_not_yet_removed"
        }

        public var what: What
        public var key: String?
        public var phase: String?
        public var text: String?
        public var before: String?
        public var after: String?

        public init(what: What, key: String? = nil, phase: String? = nil, text: String? = nil, before: String? = nil, after: String? = nil) {
            self.what = what
            self.key = key
            self.phase = phase
            self.text = text
            self.before = before
            self.after = after
        }
    }

    /// A task the change touches: its item, why, and the choices the board offers, with the one
    /// it takes when the person chooses none.
    public struct Impact: Codable, Sendable, Equatable, Hashable {
        public var taskId: String
        public var title: String
        public var state: String
        public var item: String
        public var why: PageView.Impact.Why
        public var before: String
        public var after: String?
        public var options: [PageView.Impact.Consequence]
        public var `default`: PageView.Impact.Consequence

        public init(
            taskId: String, title: String, state: String, item: String, why: PageView.Impact.Why, before: String, after: String? = nil,
            options: [PageView.Impact.Consequence], default: PageView.Impact.Consequence
        ) {
            self.taskId = taskId
            self.title = title
            self.state = state
            self.item = item
            self.why = why
            self.before = before
            self.after = after
            self.options = options
            self.default = `default`
        }

        enum CodingKeys: String, CodingKey {
            case title, state, item, why, before, after, options, `default`
            case taskId = "task_id"
        }
    }

    /// What the board said a change would do.
    public struct Answer: Codable, Sendable, Equatable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            /// What the change does, and the tasks it touches.
            case preview
            /// The plan already has this body.
            case unchanged
            /// The board refused it, in its own words.
            case refused
            /// No usable answer: `sent` says whether it left the Mac.
            case failed
        }

        public var board: String
        public var action: Action
        public var status: Status
        public var rev: Int?
        public var changes: PageView.Rows<Change>?
        public var impact: PageView.Rows<Impact>?
        public var http: Int?
        public var message: String?
        public var sent: Bool?

        public init(
            board: String, action: Action, status: Status, rev: Int? = nil, changes: PageView.Rows<Change>? = nil,
            impact: PageView.Rows<Impact>? = nil, http: Int? = nil, message: String? = nil, sent: Bool? = nil
        ) {
            self.board = board
            self.action = action
            self.status = status
            self.rev = rev
            self.changes = changes
            self.impact = impact
            self.http = http
            self.message = message
            self.sent = sent
        }
    }
}

/// plan.body: a plan's body whole, as the board holds it, for a person to change. CCCoreLink
/// makes this the `plan.body` method.
public enum PlanBodyRead: Sendable {
    public struct Params: Codable, Sendable, Equatable {
        public var board: String
        public var plan: String

        public init(board: String, plan: String) {
            self.board = board
            self.plan = plan
        }
    }

    public struct Answer: Codable, Sendable, Equatable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            case content
            case notFound = "not_found"
            case unreachable
            case notPaired = "not_paired"
            /// The board refused the read, or the plan holds text this app cannot change as it is.
            case refused
        }

        public var board: String
        public var plan: String
        public var status: Status
        public var rev: Int?
        public var state: BoardView.PlanState?
        public var title: String?
        /// Every phase and item with its key.
        public var body: PlanBody?
        public var message: String?

        public init(
            board: String, plan: String, status: Status, rev: Int? = nil, state: BoardView.PlanState? = nil, title: String? = nil,
            body: PlanBody? = nil, message: String? = nil
        ) {
            self.board = board
            self.plan = plan
            self.status = status
            self.rev = rev
            self.state = state
            self.title = title
            self.body = body
            self.message = message
        }
    }
}
