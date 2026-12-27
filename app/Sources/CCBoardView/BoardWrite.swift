import Foundation

// A write to a board (CC-29), as core/PROTOCOL.md describes it under "Writes": one action of
// a closed list, with its typed fields, never a method or a path. The data only, with no
// core: CCCoreLink makes this the `board.write` method, and only the confirmation a person
// passes behind Touch ID or the Mac's password reaches it (CCStudioModel's WriteConfirmation).
//
// CC-41 adds an owner's administration, under "An owner's administration": the board's
// settings and its copy of the zone map, its members and machines, a pairing code confirmed,
// and an invite ticket or a connector made, which `board.mint` sends and answers in secret.

/// board.write: one write a person confirmed, and how it ended. CCCoreLink makes this the
/// `board.write` method.
public enum BoardWrite: Sendable {
    /// The writes the core can send: a closed list, which the core maps to its requests.
    public enum Action: String, Codable, Sendable, CaseIterable, Hashable {
        /// Approve or deny a pending access request, recorded "via mac".
        case accessDecide = "access.decide"
        // CC-38: a task before the gate, and asking for access (TaskWrites.swift).
        /// A new task, in Triage.
        case taskCreate = "task.create"
        /// A task filed on an active plan's item.
        case taskFile = "task.file"
        /// The four answers and their properties, before the gate.
        case taskScope = "task.scope"
        /// Triage to Todo.
        case taskTodo = "task.todo"
        /// The board's draft of the four answers from one line: it writes nothing on the board.
        case taskInterview = "task.interview"
        /// An access request for a task.
        case accessRequest = "access.request"
        /// The same as ``accessDecide``, as the person signed in on this Mac, with their session and
        /// a time box (CC-37).
        case accessDecidePerson = "access.decide.person"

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

        // CC-39: plans (PlanWrites.swift). With the machine key:
        /// A new plan from Markdown, a draft until a person activates it.
        case planCreate = "plan.create"
        /// A change to a draft.
        case planChange = "plan.change"
        /// A proposal to change a plan.
        case planPropose = "plan.propose"
        /// A task put on a plan's item, or on the plan as unplanned work.
        case planLink = "plan.link"
        /// A task taken out of its plan.
        case planUnlink = "plan.unlink"
        // And a person's, with the session of the person signed in at the board's service:
        /// A change to an active plan or a draft, with the person's choices for each task it touches.
        case planChangePerson = "plan.change.person"
        /// A draft made the plan.
        case planActivate = "plan.activate"
        /// The plan closed, achieved or abandoned.
        case planClose = "plan.close"
        /// An exit criterion checked, or checked no more.
        case planExit = "plan.exit"
        /// A proposal accepted, or rejected with why.
        case planDecide = "plan.decide"
        /// Finished work said to satisfy its item as it reads now.
        case planConfirm = "plan.confirm"
        /// A hold settled by putting the task on an item or on the plan, or finished work placed.
        case planLinkPerson = "plan.link.person"
        /// A hold settled by taking the task out of the plan.
        case planUnlinkPerson = "plan.unlink.person"

        // CC-74: a task's writes as the person signed in at the board's service (AskWrites.swift).
        /// The ask of a task after the gate, its goal, non-goals and criteria, amended.
        case taskAmend = "task.amend"
        /// A cancel the board takes only from a person: sent once it refused ``taskCancel`` so.
        case taskCancelPerson = "task.cancel.person"

        // CC-41: an owner's administration, each with a person's session.
        case settingsMode = "settings.mode"
        case settingsFailurePolicy = "settings.failure_policy"
        case settingsPrPolicy = "settings.pr_policy"
        case settingsProof = "settings.proof"
        case zonesEdit = "zones.edit"
        case memberAdd = "member.add"
        case memberRole = "member.role"
        case memberRemove = "member.remove"
        case machineRevoke = "machine.revoke"
        case pairApprove = "pair.approve"
        /// An invite ticket: board.mint, whose answer is secret.
        case pairInvite = "pair.invite"
        /// A connector: board.mint, whose answer is secret.
        case pairConnector = "pair.connector"

        /// Whether `board.mint` sends it, and its answer carries what the board made (CC-41).
        public var isMint: Bool { self == .pairInvite || self == .pairConnector }

        /// Whether it is one of an owner's administration, with a person's session (CC-41).
        public var isAdmin: Bool {
            switch self {
            case .accessDecide, .taskCreate, .taskFile, .taskScope, .taskTodo, .taskInterview, .accessRequest, .accessDecidePerson: false
            case .taskStart, .taskPause, .taskCancel, .taskHandIn, .taskRenew, .taskSendBack, .taskCheck, .taskClose: false
            case .planCreate, .planChange, .planPropose, .planLink, .planUnlink, .planChangePerson, .planActivate, .planClose, .planExit,
                .planDecide, .planConfirm, .planLinkPerson, .planUnlinkPerson:
                false
            // CC-74
            case .taskAmend, .taskCancelPerson: false
            case .settingsMode, .settingsFailurePolicy, .settingsPrPolicy, .settingsProof, .zonesEdit, .memberAdd, .memberRole,
                .memberRemove, .machineRevoke, .pairApprove, .pairInvite, .pairConnector:
                true
            }
        }

        /// The credential the core sends the action's request with, as its action table names it
        /// (CC-37): CC-38's writes carry the machine key, as CC-29's decision does; of CC-40's moves,
        /// a reviewer's check and close carry the person's session, the other six the machine key;
        /// CC-39's plan writes carry the machine key, and a plan's person steps the person's session;
        /// CC-74's amendment of the ask and a cancel the board takes only from a person, the person's.
        public var credential: Credential {
            switch self {
            case .accessDecide, .taskCreate, .taskFile, .taskScope, .taskTodo, .taskInterview, .accessRequest: .machine
            case .accessDecidePerson: .person
            // CC-40.
            case .taskStart, .taskPause, .taskCancel, .taskHandIn, .taskRenew, .taskSendBack: .machine
            case .taskCheck, .taskClose: .person
            // CC-39: a plan's writes with the machine key, then a person's steps.
            case .planCreate, .planChange, .planPropose, .planLink, .planUnlink: .machine
            case .planChangePerson, .planActivate, .planClose, .planExit, .planDecide, .planConfirm, .planLinkPerson, .planUnlinkPerson:
                .person
            // CC-74: the ask after the gate, and a cancel the board takes only from a person.
            case .taskAmend, .taskCancelPerson: .person
            // CC-41: an owner's administration goes with the person's session, never the key.
            case .settingsMode, .settingsFailurePolicy, .settingsPrPolicy, .settingsProof, .zonesEdit, .memberAdd, .memberRole,
                .memberRemove, .machineRevoke, .pairApprove, .pairInvite, .pairConnector:
                .person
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

    /// The fields of ``Action/accessDecide``: which request, and the decision.
    public struct DecideFields: Codable, Sendable, Hashable {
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

    /// The fields of ``Action/accessDecidePerson`` (CC-37): which request, the decision, and how
    /// long an approval opens the zone for.
    public struct DecidePersonFields: Codable, Sendable, Hashable {
        /// The access request's id, as `REQ-7`.
        public var request: String
        public var decision: Decision
        public var timeBox: TimeBox

        public init(request: String, decision: Decision, timeBox: TimeBox) {
            self.request = request
            self.decision = decision
            self.timeBox = timeBox
        }

        enum CodingKeys: String, CodingKey {
            case request, decision
            case timeBox = "time_box"
        }
    }

    /// The fields of one of CC-41's actions, an owner's administration: only those its row
    /// names are set.
    public struct AdminFields: Codable, Sendable, Hashable {
        /// settings.mode: `memory` or `governance`.
        public var mode: String?
        /// settings.failure_policy: `open`, `closed`, `reads` or `journal`.
        public var policy: String?
        /// settings.pr_policy: whether agents open pull requests.
        public var prOpen: Bool?
        /// settings.pr_policy: `owner/name`.
        public var githubRepo: String?
        /// settings.pr_policy: a `CC_*` binding's name, never a secret.
        public var credential: String?
        /// settings.proof: the note, whole.
        public var notes: String?
        /// settings.proof: the checks a CI close requires, whole.
        public var ciRequired: [String]?
        /// settings.proof: an address added, or put in place of the one with its label.
        public var addUrl: ProofURL?
        /// settings.proof: the label of an address removed.
        public var removeUrl: String?
        /// zones.edit: the zone's id.
        public var zone: String?
        public var risk: String?
        public var defaultPolicy: String?
        /// zones.edit: the owner's email.
        public var owner: String?
        public var addPaths: [String]?
        public var removePaths: [String]?
        /// member.add: the address.
        public var email: String?
        /// member.add and member.role: `owner` or `member`.
        public var role: String?
        /// member.role and member.remove: the member's user id.
        public var member: String?
        /// machine.revoke: the machine's 12 hex digits.
        public var machine: String?
        /// pair.approve: the code, `XXXX-XXXX`.
        public var code: String?
        /// pair.approve: the board's service, while this Mac pairs with a board the core holds no key for.
        public var base: String?
        /// pair.invite and pair.connector: what the machine is called.
        public var label: String?

        /// The fields of one of CC-41's actions: none set but those given.
        public init() {}

        enum CodingKeys: String, CodingKey {
            case mode, policy, credential, notes, zone, risk, owner, email, role, member, machine, code, base, label
            case prOpen = "pr_open"
            case githubRepo = "github_repo"
            case ciRequired = "ci_required"
            case addUrl = "add_url"
            case removeUrl = "remove_url"
            case defaultPolicy = "default_policy"
            case addPaths = "add_paths"
            case removePaths = "remove_paths"
        }
    }

    /// An address where a verifier looks, by its label (CC-41).
    public struct ProofURL: Codable, Sendable, Hashable {
        public var label: String
        public var url: String

        public init(label: String, url: String) {
            self.label = label
            self.url = url
        }
    }

    /// An action's typed fields, one case for each action: the action is the case's.
    public enum Fields: Sendable, Hashable {
        case accessDecide(DecideFields)
        // CC-38.
        case taskCreate(TaskCreate)
        case taskFile(TaskFile)
        case taskScope(TaskScope)
        case taskTodo(TaskTodo)
        case taskInterview(TaskInterview)
        case accessRequest(AccessRequest)
        // CC-37.
        case accessDecidePerson(DecidePersonFields)
        // CC-40.
        case move(Move)
        // CC-39.
        case plan(PlanFields)
        // CC-41: one of an owner's administration, which its action names.
        case admin(Action, AdminFields)
        // CC-74: the ask after the gate. The person's cancel is a move (MoveWrites.swift).
        case taskAmend(TaskAmend)

        /// The action these fields are of.
        public var action: Action {
            switch self {
            case .accessDecide: .accessDecide
            case .taskCreate: .taskCreate
            case .taskFile: .taskFile
            case .taskScope: .taskScope
            case .taskTodo: .taskTodo
            case .taskInterview: .taskInterview
            case .accessRequest: .accessRequest
            case .accessDecidePerson: .accessDecidePerson
            // CC-40.
            case .move(let move): move.action
            case .plan(let fields): fields.action
            case .admin(let action, _): action
            case .taskAmend: .taskAmend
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

        /// Approve or deny `request` on `board` as the signed-in person, an approval for `timeBox` (CC-37).
        public static func decideAsPerson(board: String, request: String, decision: Decision, timeBox: TimeBox) -> Params {
            Params(board: board, fields: .accessDecidePerson(DecidePersonFields(request: request, decision: decision, timeBox: timeBox)))
        }

        /// One of an owner's administration (CC-41): `action`, one of CC-41's, with its fields.
        public init(board: String, action: Action, fields: AdminFields) {
            self.init(board: board, fields: .admin(action, fields))
        }

        /// The fields of one of an owner's administration; nil for any other write (CC-41).
        public var admin: AdminFields? {
            guard case .admin(_, let fields) = fields else { return nil }
            return fields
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
            case .taskCreate: fields = .taskCreate(try container.decode(TaskCreate.self, forKey: .fields))
            case .taskFile: fields = .taskFile(try container.decode(TaskFile.self, forKey: .fields))
            case .taskScope: fields = .taskScope(try container.decode(TaskScope.self, forKey: .fields))
            case .taskTodo: fields = .taskTodo(try container.decode(TaskTodo.self, forKey: .fields))
            case .taskInterview: fields = .taskInterview(try container.decode(TaskInterview.self, forKey: .fields))
            case .accessRequest: fields = .accessRequest(try container.decode(AccessRequest.self, forKey: .fields))
            case .accessDecidePerson: fields = .accessDecidePerson(try container.decode(DecidePersonFields.self, forKey: .fields))
            // CC-40.
            case .taskStart, .taskPause, .taskCancel, .taskHandIn, .taskRenew, .taskSendBack, .taskCheck, .taskClose:
                fields = .move(try Move(action, from: container.superDecoder(forKey: .fields)))
            // CC-39.
            case .planCreate, .planChange, .planPropose, .planLink, .planUnlink, .planChangePerson, .planActivate, .planClose, .planExit,
                .planDecide, .planConfirm, .planLinkPerson, .planUnlinkPerson:
                fields = .plan(try PlanFields.decode(action, from: container.superDecoder(forKey: .fields)))
            // CC-74
            case .taskAmend: fields = .taskAmend(try container.decode(TaskAmend.self, forKey: .fields))
            case .taskCancelPerson: fields = .move(try Move(action, from: container.superDecoder(forKey: .fields)))
            // CC-41
            case let action:
                fields = .admin(action, try container.decode(AdminFields.self, forKey: .fields))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(board, forKey: .board)
            try container.encode(action, forKey: .action)
            switch fields {
            case .accessDecide(let fields): try container.encode(fields, forKey: .fields)
            case .taskCreate(let fields): try container.encode(fields, forKey: .fields)
            case .taskFile(let fields): try container.encode(fields, forKey: .fields)
            case .taskScope(let fields): try container.encode(fields, forKey: .fields)
            case .taskTodo(let fields): try container.encode(fields, forKey: .fields)
            case .taskInterview(let fields): try container.encode(fields, forKey: .fields)
            case .accessRequest(let fields): try container.encode(fields, forKey: .fields)
            case .accessDecidePerson(let fields): try container.encode(fields, forKey: .fields)
            // CC-40.
            case .move(let move): try move.encode(to: container.superEncoder(forKey: .fields))
            // CC-39.
            case .plan(let fields): try fields.encode(to: container.superEncoder(forKey: .fields))
            case .admin(_, let fields): try container.encode(fields, forKey: .fields)
            case .taskAmend(let fields): try container.encode(fields, forKey: .fields)
            }
        }
    }

    /// How a write ended, as the core answers it. board.mint's answer carries what the board
    /// made, which nothing prints: its description, its debug description and its mirror say
    /// only that it is there (CC-41).
    public struct Answer: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
        CustomReflectable
    {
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
        // CC-38: what a task's write made, and a refusal's words field by field.
        /// Done: the task it made, concerns or moved; a plan write's, the task it linked, took out or
        /// confirmed.
        public var task: String?
        /// Done: the plan item a task was filed on, as `P-1#2`.
        public var item: String?
        /// Done: the access request it made, or the one already pending.
        public var request: String?
        /// Done: the interview's draft.
        public var draft: Draft?
        /// Refused: the board's words field by field, when it gave them so.
        public var failures: [Failure]?
        // CC-40: what a move's answer says.
        /// Done: the branch the grant of a start, a send-back or a renewal binds.
        public var branch: String?
        /// Done: when that grant ends, ISO 8601.
        public var expires: String?
        /// Done: whether the board kept a hand-in's note.
        public var noteKept: Bool?
        // CC-39: what a plan write made or changed.
        /// Done: the plan it made or changed, as `P-3`.
        public var plan: String?
        /// Done: the plan's revision now.
        public var rev: Int?
        /// Done: the number of the proposal it made or decided.
        public var proposal: Int?
        /// Done: each task whose consequence of a change could not land, in the board's words.
        public var failed: [PlanFailure]?
        // CC-41
        /// Done: what the board said beside it, such as that an address was a member already.
        public var note: String?
        /// board.mint's pair.invite, done: the ticket, a poll token `cycle connect` takes once.
        public var ticket: String?
        /// board.mint's pair.invite, done: when the ticket expires.
        public var expiresAt: String?
        /// board.mint's pair.connector, done: the connector's URL, which carries a machine key.
        public var url: String?
        /// board.mint's pair.connector, done (CC-82): the id the board's machines list gives the
        /// connector, the first 12 hex digits of its key's SHA-256. Not secret: the list shows it
        /// to every member, and nothing of the key can be had from it.
        public var machine: String?
        /// CC-73: task.create's and task.scope's, done: the open tasks that expect or touched the
        /// files the task expects, as the board's answer names them; nil when it names none.
        public var overlaps: BoardView.Rows<PageView.OverlapTask>? = nil

        public init(
            board: String, action: Action, status: Status, recordedBy: String? = nil, http: Int? = nil, message: String? = nil,
            sent: Bool? = nil, task: String? = nil, item: String? = nil, request: String? = nil, draft: Draft? = nil,
            failures: [Failure]? = nil, branch: String? = nil, expires: String? = nil, noteKept: Bool? = nil,
            plan: String? = nil, rev: Int? = nil, proposal: Int? = nil, failed: [PlanFailure]? = nil, note: String? = nil,
            ticket: String? = nil, expiresAt: String? = nil, url: String? = nil, machine: String? = nil
        ) {
            self.board = board
            self.action = action
            self.status = status
            self.recordedBy = recordedBy
            self.http = http
            self.message = message
            self.sent = sent
            self.task = task
            self.item = item
            self.request = request
            self.draft = draft
            self.failures = failures
            self.branch = branch
            self.expires = expires
            self.noteKept = noteKept
            self.plan = plan
            self.rev = rev
            self.proposal = proposal
            self.failed = failed
            self.note = note
            self.ticket = ticket
            self.expiresAt = expiresAt
            self.url = url
            self.machine = machine
        }

        enum CodingKeys: String, CodingKey {
            case board, action, status, http, message, sent, note, ticket, url
            // CC-82.
            case machine
            case recordedBy = "recorded_by"
            case task, item, request, draft, failures
            // CC-40.
            case branch, expires
            case noteKept = "note_kept"
            // CC-39.
            case plan, rev, proposal, failed
            case expiresAt = "expires_at"
            case overlaps  // CC-73
        }

        public var description: String {
            let made = ticket != nil || url != nil ? ", what it made redacted" : ""
            return "\(action.rawValue) on \(board) \(status.rawValue)\(http.map { " (\($0))" } ?? "")\(made)"
        }

        public var debugDescription: String { "BoardWrite.Answer(\(description))" }

        public var customMirror: Mirror {
            Mirror(
                self,
                children: [
                    "board": board, "action": action.rawValue, "status": status.rawValue, "http": http ?? 0, "message": message ?? "",
                    "task": task ?? "", "made": ticket != nil || url != nil ? "redacted" : "none",
                ])
        }
    }

    /// The most characters of the board's own words a refusal carries: the core's 2,000.
    public static let refusalLength = 2_000
}
