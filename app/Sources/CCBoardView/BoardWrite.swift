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

        /// The credential the core sends the action's request with, as its action table names it
        /// (CC-37): CC-38's writes carry the machine key, as CC-29's decision does; of CC-40's moves,
        /// a reviewer's check and close carry the person's session, the other six the machine key;
        /// CC-39's plan writes carry the machine key, and a plan's person steps the person's session.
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
            case let action: fields = .plan(try PlanFields.decode(action, from: container.superDecoder(forKey: .fields)))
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

        public init(
            board: String, action: Action, status: Status, recordedBy: String? = nil, http: Int? = nil, message: String? = nil,
            sent: Bool? = nil, task: String? = nil, item: String? = nil, request: String? = nil, draft: Draft? = nil,
            failures: [Failure]? = nil, branch: String? = nil, expires: String? = nil, noteKept: Bool? = nil,
            plan: String? = nil, rev: Int? = nil, proposal: Int? = nil, failed: [PlanFailure]? = nil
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
        }

        enum CodingKeys: String, CodingKey {
            case board, action, status, http, message, sent
            case recordedBy = "recorded_by"
            case task, item, request, draft, failures
            // CC-40.
            case branch, expires
            case noteKept = "note_kept"
            // CC-39.
            case plan, rev, proposal, failed
        }
    }

    /// The most characters of the board's own words a refusal carries: the core's 2,000.
    public static let refusalLength = 2_000
}
