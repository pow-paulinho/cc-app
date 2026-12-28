import CCBoardView
import CCSessions
import Foundation

// A task's writes before the gate, and asking for access (CC-38), as a person proposes them
// from a form: each goes through CC-29's one path, the confirmation sheet behind Touch ID or
// the Mac's password, as a ``ProposedWrite``. What the board's rules allow is the board's to
// say: the app sends what the person typed, and shows the board's refusal word for word.

/// One of a task's writes before the gate, or an access request, as a person proposed it.
public enum TaskWrite: Hashable, Sendable {
    /// A new task, in Triage. `requestedBy`: the address of whoever paired the Mac, when the
    /// app knows it; without it the board records the task as asked by "unknown".
    case create(title: String, requestedBy: String?)
    /// A task filed on an active plan's item. `itemText`: the item's text, which names the
    /// task when `title` is nil.
    case file(plan: String, item: String, itemText: String, title: String?)
    /// The four answers and their properties: only the fields a person changed. `title`: the
    /// task's, for the sheet.
    case scope(title: String, fields: BoardWrite.TaskScope)
    /// Triage to Todo.
    case todo(task: String, title: String)
    /// The board's draft of the four answers from one line, for the task `task`: it writes
    /// nothing on the board.
    case interview(task: String?, request: String)
    /// An access request for a task: `zoneName`, the zone's name when the board view has it.
    case askForAccess(task: String, title: String, zone: String, zoneName: String?, mode: BoardView.Mode, reason: String, alternative: String)
    /// CC-74: the ask of a started task amended, only the fields a person changed, as the person
    /// signed in: never with the machine key. `title`: the task's, for the sheet.
    case amend(title: String, fields: BoardWrite.TaskAmend)

    /// What the core is asked to send.
    func params(board: BoardName) -> BoardWrite.Params {
        let fields: BoardWrite.Fields =
            switch self {
            case .create(let title, let requestedBy): .taskCreate(BoardWrite.TaskCreate(title: title, requestedBy: requestedBy))
            case .file(let plan, let item, _, let title): .taskFile(BoardWrite.TaskFile(plan: plan, item: item, title: title))
            case .scope(_, let fields): .taskScope(fields)
            case .todo(let task, _): .taskTodo(BoardWrite.TaskTodo(task: task))
            case .interview(_, let request): .taskInterview(BoardWrite.TaskInterview(request: request))
            case .askForAccess(let task, _, let zone, _, let mode, let reason, let alternative):
                .accessRequest(BoardWrite.AccessRequest(task: task, zone: zone, mode: mode, reason: reason, alternative: alternative))
            case .amend(_, let fields): .taskAmend(fields)
            }
        return BoardWrite.Params(board: board.description, fields: fields)
    }

    /// What the system's Touch ID prompt says CC is trying to do, after "CC is trying to".
    func authenticationReason(board: BoardName) -> String {
        switch self {
        case .create: "file a new task on \(board)"
        case .file(let plan, let item, _, _): "file a task on \(plan)#\(item) on \(board)"
        case .scope(_, let fields): "save the spec of \(fields.task) on \(board)"
        case .todo(let task, _): "move \(task) to Todo on \(board)"
        case .interview: "ask \(board) for a draft of the four answers"
        case .askForAccess(let task, _, let zone, _, let mode, _, _): "ask for \(mode.rawValue) access to \(zone) for \(task) on \(board)"
        case .amend(_, let fields): "amend the ask of \(fields.task) on \(board)"
        }
    }

    /// Whether it goes as the person signed in, never with the machine key (CC-74): the
    /// amendment of the ask, which the board takes only from a person.
    var isPersons: Bool {
        if case .amend = self { return true }
        return false
    }

    /// Whether the board records whoever paired the key as who asks: so its answer names them.
    var recordsThePairer: Bool {
        switch self {
        case .file, .askForAccess: true
        case .create, .scope, .todo, .interview, .amend: false
        }
    }
}

/// What a task's write made, from the board's answer (CC-38), what a move moved (CC-40), or what
/// a plan's write made or changed (CC-39).
public struct WriteMade: Hashable, Sendable {
    /// The task it made or concerns; a plan's write's, the task it linked, took out or confirmed.
    public var task: String?
    /// The plan item a task was filed on, as `P-1#2`.
    public var item: String?
    /// The access request it made, or the one already pending.
    public var request: String?
    /// The interview's draft.
    public var draft: BoardWrite.Draft?
    // CC-40: what a move's answer says.
    /// The branch the grant of a start, a send-back or a renewal binds.
    public var branch: String?
    /// When that grant ends: ISO 8601, as the board wrote it.
    public var expires: String?
    /// Whether the board kept a hand-in's note.
    public var noteKept: Bool?

    // CC-39: what a plan's write made or changed.
    /// The plan it made or changed, as `P-3`.
    public var plan: String?
    /// The plan's revision now.
    public var rev: Int?
    /// The proposal it made or decided.
    public var proposal: Int?
    /// Each task whose consequence of a change could not land, in the board's words.
    public var failed: [PlanFailure]
    /// CC-60: how a session's start ended, as the core answered it.
    public var session: SessionStart.Result? = nil
    /// CC-73: the open tasks that expect or touched the files the task expects, as a new task's
    /// or a scoping's answer names them; nil when it names none.
    public var overlaps: BoardView.Rows<PageView.OverlapTask>? = nil
    /// CC-75: the project the board made, or the repository it added.
    public var project: ProjectMade? = nil

    public init(
        task: String? = nil, item: String? = nil, request: String? = nil, draft: BoardWrite.Draft? = nil, branch: String? = nil,
        expires: String? = nil, noteKept: Bool? = nil, plan: String? = nil, rev: Int? = nil, proposal: Int? = nil,
        failed: [PlanFailure] = []
    ) {
        self.task = task
        self.item = item
        self.request = request
        self.draft = draft
        self.branch = branch
        self.expires = expires
        self.noteKept = noteKept
        self.plan = plan
        self.rev = rev
        self.proposal = proposal
        self.failed = failed
    }

    public var isEmpty: Bool {
        task == nil && item == nil && request == nil && draft == nil && branch == nil && expires == nil && noteKept == nil && plan == nil
            && rev == nil && proposal == nil && failed.isEmpty && session == nil && overlaps == nil && project == nil
    }
}

extension TaskWrite {
    /// The address of whoever paired the Mac, as the board's answer to this write names it: a
    /// filing on a plan's item and an access request are recorded in their name (CC-38).
    func pairer(in outcome: WriteOutcome) -> String? {
        guard recordsThePairer, case .done(let recordedBy?, _) = outcome, StudioState.isAddress(recordedBy) else { return nil }
        return recordedBy
    }
}

extension StudioState {
    /// The address of whoever paired this Mac with `board`, when the app learned it from an
    /// answer of the board's: a new task says who asks with it (CC-38).
    public func pairer(of board: BoardName) -> String? {
        decisions[board]?.recordedBy.flatMap { Self.isAddress($0) ? $0 : nil }
    }

    /// An address, as a person's is: not the board's `machine:<label>`, nor "unknown". At most the
    /// 100 UTF-16 code units the core takes of who asks (CC-87).
    static func isAddress(_ text: String) -> Bool {
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !text.contains(where: \.isWhitespace)
            && text.utf16.count <= 100
    }
}
