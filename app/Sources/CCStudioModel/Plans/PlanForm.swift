import CCBoardView
import Foundation

// A plan's forms (CC-39): a new plan from Markdown, a proposal, a link, a close, a rejection,
// a move. Each holds what the person types, checks it against the board's limits without
// cutting a character, and proposes one write to the confirmation sheet, which hangs over it
// until the write ends. The app writes none of the text: an empty title is the board's to
// take from the Markdown, and every other field is the person's.

/// One form: what the person typed, and the write it makes of it.
@MainActor
public final class PlanForm: PlanSheetViewModel {
    public let kind: PlanFormKind
    /// Whether a person is signed in on this Mac, whose session a person's step carries.
    public let signedIn: Bool
    public var onChange: (@MainActor () -> Void)?
    /// Called once, as the form closes: with the outcome of its write, when one ended done.
    public var onClose: (@MainActor (WriteOutcome?) -> Void)?

    /// What the person typed or chose, by field.
    public private(set) var values: [String: String]
    /// The confirmation sheet is over the form.
    public private(set) var confirming = false
    /// How the form's last write ended, when it did not end done.
    public private(set) var last: WriteOutcome?
    private let propose: @MainActor (ProposedWrite, @escaping @MainActor (WriteOutcome?) -> Void) -> Bool
    private var closed = false

    /// `propose`: hands the write to the confirmation sheet, and is told how it ended as the
    /// sheet closes; false when the sheet could not open.
    public init(
        _ kind: PlanFormKind, signedIn: Bool,
        propose: @escaping @MainActor (ProposedWrite, @escaping @MainActor (WriteOutcome?) -> Void) -> Bool
    ) {
        self.kind = kind
        self.signedIn = signedIn
        self.propose = propose
        switch kind {
        case .close: values = ["outcome": PlanClose.Outcome.achieved.rawValue]
        case .link: values = ["item": ""]
        case .move(_, _, _, _, _, let items, _): values = ["item": items.first?.key ?? ""]
        default: values = [:]
        }
    }

    /// Whether the form's write is a person's.
    public var isPerson: Bool {
        switch kind {
        case .newPlan, .propose, .link: false
        case .close, .reject: true
        case .move(_, _, _, _, _, _, let person): person
        }
    }

    public var screen: PlanSheetScreen { PlanFormPresenter.screen(self) }

    public func set(_ field: String, to value: String) {
        guard !confirming, values[field] != value else { return }
        values[field] = value
        last = nil
        onChange?()
    }

    public func perform(_ action: PlanSheetAction) {
        guard action == .submit, !confirming, !isPerson || signedIn, let write = PlanFormPresenter.write(self) else { return }
        let opened = propose(ProposedWrite(board: kind.board, plan: write)) { [weak self] outcome in
            self?.ended(outcome)
        }
        guard opened else { return }
        confirming = true
        onChange?()
    }

    private func ended(_ outcome: WriteOutcome?) {
        confirming = false
        if case .done = outcome {
            close(outcome)
            return
        }
        // Cancelled, refused or failed: the form stays, with what the person typed.
        last = outcome
        onChange?()
    }

    public func cancel() {
        guard !confirming else { return }
        close(nil)
    }

    /// The form held as a write it proposed ended: for the catalog and the tests.
    public func hold(_ outcome: WriteOutcome) {
        ended(outcome)
    }

    private func close(_ outcome: WriteOutcome?) {
        guard !closed else { return }
        closed = true
        onClose?(outcome)
    }

    func value(_ field: String) -> String { values[field] ?? "" }
}

/// A form's words, its checks, and the write it makes.
@MainActor
public enum PlanFormPresenter {
    static func screen(_ form: PlanForm) -> PlanSheetScreen {
        let fields = fields(form)
        let write = write(form)
        let blocked = form.isPerson && !form.signedIn
        var status: WriteSheetStatus?
        if blocked {
            status = WriteSheetStatus(
                tone: .warning, text: "Sign in to \(signInPhrase(form.kind)). Nothing is sent from this form until then.",
                detail:
                    "CC sends a person's step with the session of a member of \(form.kind.board.tenant) signed in on this Mac, never with this Mac's key. "
                    + "To sign in: \(AccountPresenter.menuSignIn) in CC's menu.")
        } else if form.confirming {
            status = WriteSheetStatus(tone: .busy, text: "Waiting on the confirmation…", detail: nil)
        } else if let last = form.last {
            status = lastStatus(last, board: form.kind.board)
        }
        return PlanSheetScreen(
            title: title(form.kind), lede: lede(form.kind), facts: facts(form.kind), groups: [PlanFieldGroup(id: "form", fields: fields)],
            status: status, primary: PlanSheetButton(text: primary(form.kind), action: .submit, isEnabled: write != nil && !blocked && !form.confirming),
            isBusy: form.confirming)
    }

    static func lastStatus(_ outcome: WriteOutcome, board: BoardName) -> WriteSheetStatus? {
        switch outcome {
        // CC-41's two are an owner's administration's, never a plan's.
        // CC-62: and cycle's end is a move's, never a plan's.
        case .done, .changed, .made, .ran: nil
        case .refused(_, let message, _): WriteSheetStatus(tone: .danger, text: "\(board) refused it, in its words:", detail: message)
        case .failed(let message, let sent):
            WriteSheetStatus(tone: sent ? .warning : .danger, text: sent ? "No answer came back that CC can read." : "Nothing was sent.", detail: message)
        }
    }

    static func title(_ kind: PlanFormKind) -> String {
        switch kind {
        case .newPlan: "New plan from Markdown"
        case .propose(_, let plan, _): "Propose a change to \(plan)"
        case .link(_, let plan, _, _): "Link a task to \(plan)"
        case .close(_, let plan, _): "Close \(plan)"
        case .reject(_, _, _, let proposal, _): "Reject proposal #\(proposal)"
        case .move(_, _, _, let task, _, _, _): "Move \(task) onto an item"
        }
    }

    static func lede(_ kind: PlanFormKind) -> String {
        switch kind {
        case .newPlan(let board):
            "Paste a plan: \"## Phase\" headings with \"- item\" bullets, and under a phase \"### Exit\" and \"### Not yet\". "
                + "\(board) makes it a draft, which changes nothing until a person activates it. CC sends what you wrote, as you wrote it."
        case .propose:
            "A proposal waits on the plan for a person to decide. It changes nothing by itself."
        case .link:
            "A task on an item works toward it; a task in the plan on no item is unplanned work. Finished work and a held task are a person's to place."
        case .close:
            "Tasks still open stay on the board, outside any plan. The plan becomes history."
        case .reject:
            "The agent that proposed it reads why. Nothing in the plan changes."
        case .move(_, let plan, _, let task, _, _, let person):
            person
                ? "Putting \(task) on an item settles where it stands in \(plan): a person's call."
                : "Putting \(task) on an item says it works toward that item."
        }
    }

    static func facts(_ kind: PlanFormKind) -> [PageFact] {
        switch kind {
        case .newPlan(let board): [PageFact(label: "Board", value: board.description)]
        case .propose(_, let plan, let title), .link(_, let plan, let title, _), .close(_, let plan, let title):
            [PageFact(label: "Plan", value: "\(plan) · \(title)")]
        case .reject(_, let plan, let title, let proposal, let text):
            [PageFact(label: "Plan", value: "\(plan) · \(title)"), PageFact(label: "Proposal", value: "#\(proposal) · \(text)")]
        case .move(_, let plan, let title, let task, let taskTitle, _, _):
            [PageFact(label: "Plan", value: "\(plan) · \(title)"), PageFact(label: "Task", value: "\(task) · \(taskTitle)")]
        }
    }

    static func primary(_ kind: PlanFormKind) -> String {
        switch kind {
        case .newPlan: "Create draft"
        case .propose: "Propose"
        case .link: "Link"
        case .close: "Close plan…"
        case .reject: "Reject…"
        case .move: "Move"
        }
    }

    static func signInPhrase(_ kind: PlanFormKind) -> String {
        switch kind {
        case .close(_, let plan, _): "close \(plan)"
        case .reject(_, _, _, let proposal, _): "reject proposal #\(proposal)"
        case .move(_, let plan, _, let task, _, _, _): "settle \(task)'s place in \(plan)"
        default: "do this"
        }
    }

    static func itemChoices(_ items: [PlanItemChoice], plan: String, unplanned: Bool) -> [PlanChoice] {
        (unplanned ? [PlanChoice(value: "", text: "The plan itself, as unplanned work")] : [])
            + items.map { PlanChoice(value: $0.key, text: "\(plan)#\($0.key) · \($0.text)") }
    }

    static func fields(_ form: PlanForm) -> [PlanFieldRow] {
        let value = form.value
        switch form.kind {
        case .newPlan:
            return [
                PlanFieldRow(
                    id: "title", label: "Title", value: value("title"), placeholder: "Taken from the first heading when empty",
                    error: PlanText.problem(value("title"), max: PlanLimits.title, required: false, what: "The title")),
                PlanFieldRow(
                    id: "markdown", label: "Markdown", value: value("markdown"), placeholder: "# A plan\n\n## A phase\n- An item",
                    kind: .text, error: shown(value("markdown"), PlanText.problem(value("markdown"), max: PlanLimits.markdown, required: true, what: "The Markdown"))),
            ]
        case .propose:
            return [
                PlanFieldRow(
                    id: "text", label: "Proposal", value: value("text"), placeholder: "What should change, and why", kind: .text,
                    error: shown(value("text"), PlanText.problem(value("text"), max: PlanLimits.note, required: true, what: "The proposal")))
            ]
        case .link(_, let plan, _, let items):
            return [
                PlanFieldRow(
                    id: "task", label: "Task", value: value("task"), placeholder: "CC-12",
                    error: value("task").isEmpty || taskId(value("task")) != nil ? nil : "A task's id reads like CC-12."),
                PlanFieldRow(id: "item", label: "Onto", value: value("item"), kind: .choice(itemChoices(items, plan: plan, unplanned: true))),
            ]
        case .close:
            return [
                PlanFieldRow(
                    id: "outcome", label: "Outcome", value: value("outcome"),
                    kind: .choice([PlanChoice(value: "achieved", text: "Achieved"), PlanChoice(value: "abandoned", text: "Abandoned")])),
                PlanFieldRow(
                    id: "summary", label: "Summary", value: value("summary"), placeholder: "What it achieved, or why it stopped — kept on the plan",
                    kind: .text, error: PlanText.problem(value("summary"), max: PlanLimits.note, required: false, what: "The summary")),
            ]
        case .reject:
            return [
                PlanFieldRow(
                    id: "reason", label: "Why not", value: value("reason"), placeholder: "Why not — the agent that proposed it reads this",
                    kind: .text, error: shown(value("reason"), PlanText.problem(value("reason"), max: PlanLimits.note, required: true, what: "Why not")))
            ]
        case .move(_, let plan, _, _, _, let items, _):
            return [PlanFieldRow(id: "item", label: "Onto", value: value("item"), kind: .choice(itemChoices(items, plan: plan, unplanned: false)))]
        }
    }

    /// A required field's problem, once the person typed something: an empty form is not wrong yet.
    static func shown(_ value: String, _ problem: String?) -> String? {
        value.isEmpty ? nil : problem
    }

    /// The task id typed, as the board writes ids: nil when it is not one.
    static func taskId(_ text: String) -> String? {
        let id = PlanText.trimmed(text).uppercased()
        return id.wholeMatch(of: /[A-Z][A-Z0-9]{0,15}-[0-9]{1,9}/) == nil ? nil : id
    }

    /// The write the form makes of what the person typed: nil while it cannot go.
    static func write(_ form: PlanForm) -> PlanWrite? {
        let value = form.value
        switch form.kind {
        case .newPlan:
            let markdown = value("markdown")
            let title = PlanText.trimmed(value("title"))
            guard PlanText.problem(markdown, max: PlanLimits.markdown, required: true, what: "") == nil,
                PlanText.problem(value("title"), max: PlanLimits.title, required: false, what: "") == nil
            else { return nil }
            return PlanWrite(.create(PlanCreate(markdown: markdown, title: title.isEmpty ? nil : title)))
        case .propose(_, let plan, let planTitle):
            let text = value("text")
            guard PlanText.problem(text, max: PlanLimits.note, required: true, what: "") == nil else { return nil }
            return PlanWrite(.propose(PlanPropose(plan: plan, text: text)), planTitle: planTitle)
        case .link(_, let plan, let planTitle, let items):
            guard let task = taskId(value("task")) else { return nil }
            let key = value("item")
            let item = items.first { $0.key == key }
            return PlanWrite(.link(PlanLink(task: task, plan: plan, item: item?.key)), planTitle: planTitle, detail: item?.text)
        case .close(_, let plan, let planTitle):
            let summary = value("summary")
            guard let outcome = PlanClose.Outcome(rawValue: value("outcome")),
                PlanText.problem(summary, max: PlanLimits.note, required: false, what: "") == nil
            else { return nil }
            return PlanWrite(
                .close(PlanClose(plan: plan, outcome: outcome, summary: PlanText.trimmed(summary).isEmpty ? nil : summary)), planTitle: planTitle)
        case .reject(_, let plan, let planTitle, let proposal, let text):
            let reason = value("reason")
            guard PlanText.problem(reason, max: PlanLimits.note, required: true, what: "") == nil else { return nil }
            return PlanWrite(.decide(PlanDecide(plan: plan, proposal: proposal, decision: .reject, reason: reason)), planTitle: planTitle, detail: text)
        case .move(_, let plan, let planTitle, let task, let taskTitle, let items, let person):
            guard let item = items.first(where: { $0.key == value("item") }) else { return nil }
            let link = PlanLink(task: task, plan: plan, item: item.key)
            return PlanWrite(person ? .linkPerson(link) : .link(link), planTitle: planTitle, taskTitle: taskTitle, detail: item.text)
        }
    }
}
