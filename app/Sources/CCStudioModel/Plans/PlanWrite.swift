import CCBoardView
import Foundation

// A plan's writes in the app (CC-39). Each goes through the one confirmation (CC-29): proposed
// from a page or a form, shown on the sheet, confirmed behind Touch ID or the Mac's password,
// and sent once by the core. The app writes no plan text for the person: every text a write
// carries is what they wrote, and every word of the board's refusal is shown as it said it.
// Nothing here starts a task.

/// One of a plan's writes, as a page or a form proposed it: the action's fields, and what the
/// sheet shows of what it touches, as the page read it.
public struct PlanWrite: Hashable, Sendable {
    public var fields: PlanFields
    /// The plan's title, as the page read it.
    public var planTitle: String?
    /// The title of the task the write names.
    public var taskTitle: String?
    /// What else it names, as the page read it: the item's text, the exit criterion, the
    /// proposal, the phase.
    public var detail: String?
    /// A change's lines, as the board previewed it: what it does, and to which tasks.
    public var preview: [String]

    public init(_ fields: PlanFields, planTitle: String? = nil, taskTitle: String? = nil, detail: String? = nil, preview: [String] = []) {
        self.fields = fields
        self.planTitle = planTitle
        self.taskTitle = taskTitle
        self.detail = detail
        self.preview = preview
    }

    /// The plan the write is on: nil for a new plan, and for a task taken out of its plan.
    public var plan: String? {
        switch fields {
        case .create, .unlink, .confirm, .unlinkPerson: nil
        case .change(let change), .changePerson(let change): change.plan
        case .propose(let propose): propose.plan
        case .link(let link), .linkPerson(let link): link.plan
        case .activate(let activate): activate.plan
        case .close(let close): close.plan
        case .exit(let exit): exit.plan
        case .decide(let decide): decide.plan
        }
    }

    /// The task the write names.
    public var task: String? {
        switch fields {
        case .link(let link), .linkPerson(let link): link.task
        case .unlink(let ref), .confirm(let ref), .unlinkPerson(let ref): ref.task
        default: nil
        }
    }

    /// What the system's Touch ID prompt says CC is trying to do, after "CC is trying to".
    public func authenticationReason(board: BoardName) -> String {
        "\(phrase) on \(board)"
    }

    /// What the write does, in a phrase: 'activate P-2', 'link CC-9 to P-1#3'.
    var phrase: String {
        switch fields {
        case .create: "make a draft plan"
        case .change(let change), .changePerson(let change): "change \(change.plan)"
        case .propose(let propose): "propose a change to \(propose.plan)"
        case .link(let link), .linkPerson(let link):
            link.item.map { "put \(link.task) on \(link.plan)#\($0)" } ?? "put \(link.task) in \(link.plan) as unplanned work"
        case .unlink(let ref), .unlinkPerson(let ref): "take \(ref.task) out of its plan"
        case .activate(let activate): "activate \(activate.plan)"
        case .close(let close): "close \(close.plan) as \(close.outcome.rawValue)"
        case .exit(let exit): exit.checked ? "check an exit criterion of \(exit.plan)" : "uncheck an exit criterion of \(exit.plan)"
        case .decide(let decide): "\(decide.decision.rawValue) proposal \(decide.proposal) on \(decide.plan)"
        case .confirm(let ref): "confirm \(ref.task)'s finished work"
        }
    }
}

/// What a write made or changed, from the board's answer: since CC-39, a plan's write.
public struct WriteMade: Hashable, Sendable {
    /// The task it linked, took out or confirmed.
    public var task: String?
    /// The plan it made or changed, as `P-3`.
    public var plan: String?
    /// The plan's revision now.
    public var rev: Int?
    /// The proposal it made or decided.
    public var proposal: Int?
    /// Each task whose consequence of a change could not land, in the board's words.
    public var failed: [PlanFailure]

    public init(task: String? = nil, plan: String? = nil, rev: Int? = nil, proposal: Int? = nil, failed: [PlanFailure] = []) {
        self.task = task
        self.plan = plan
        self.rev = rev
        self.proposal = proposal
        self.failed = failed
    }

    public var isEmpty: Bool { task == nil && plan == nil && rev == nil && proposal == nil && failed.isEmpty }
}

/// An item a task can be put on, as the plan's page read it.
public struct PlanItemChoice: Hashable, Sendable {
    public var key: String
    public var text: String
    /// The phase's heading.
    public var phase: String

    public init(key: String, text: String, phase: String) {
        self.key = key
        self.text = text
        self.phase = phase
    }
}

/// One of a plan's steps, as a page offers it (CC-39): a write confirmed in the sheet at
/// once, a form the person fills first, or the plan's editor. None sends anything itself.
public enum PlanStep: Hashable, Sendable {
    /// Straight to the confirmation sheet: activate, check an exit criterion, accept a
    /// proposal as it is, confirm finished work, take a task out.
    case confirm(ProposedWrite)
    /// A form first: a new plan from Markdown, a proposal, a link, a close, a rejection, a move.
    case form(PlanFormKind)
    /// The plan's editor: its body read whole, changed, what the change does shown, then sent.
    case change(board: BoardName, plan: String, title: String)
}

/// The forms of a plan's steps.
public enum PlanFormKind: Hashable, Sendable {
    /// New plan from Markdown, on a board: a draft, with the machine key.
    case newPlan(BoardName)
    /// Propose a change to a plan, in the person's words.
    case propose(BoardName, plan: String, title: String)
    /// Link a task, by its id, to one of the plan's items or to the plan as unplanned work.
    case link(BoardName, plan: String, title: String, items: [PlanItemChoice])
    /// Close a plan: achieved or abandoned, with a summary. A person's.
    case close(BoardName, plan: String, title: String)
    /// Reject a proposal, with why. A person's.
    case reject(BoardName, plan: String, title: String, proposal: Int, text: String)
    /// Put a task on one of the plan's items: a hold settled, or unplanned work moved. A
    /// person's when the task is held or its work finished.
    case move(BoardName, plan: String, title: String, task: String, taskTitle: String, items: [PlanItemChoice], person: Bool)

    public var board: BoardName {
        switch self {
        case .newPlan(let board), .propose(let board, _, _), .link(let board, _, _, _), .close(let board, _, _),
            .reject(let board, _, _, _, _), .move(let board, _, _, _, _, _, _):
            board
        }
    }
}
