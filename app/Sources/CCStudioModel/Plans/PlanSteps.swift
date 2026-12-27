import CCBoardView
import Foundation

// The steps the plans' page and a plan's page offer (CC-39), as the plan's state allows them:
// the page's own, under its title, and each row's, beside it. Every step opens a form, the
// plan's editor or straight the confirmation sheet; none sends anything itself, and none
// starts a task. A person's step is offered whether or not a person is signed in on this Mac
// for the board (CC-37): without one, what it opens says to sign in and sends nothing, and the
// page says so once, with who is signed in when it is somebody outside the board's organization.

/// A page's plan steps.
public struct PlanControls: Equatable, Sendable {
    /// The page's own steps, under its title, in reading order.
    public let steps: [PlanStepButton]
    /// Each row's steps, by ``PlanControls/key(section:row:)``.
    public let rows: [String: [PlanStepButton]]
    /// One line under the steps: a person's steps need a person signed in on this Mac.
    public let note: String?

    public init(steps: [PlanStepButton], rows: [String: [PlanStepButton]] = [:], note: String? = nil) {
        self.steps = steps
        self.rows = rows
        self.note = note
    }

    /// Where a row's steps are kept: its part's id and its own.
    public static func key(section: String, row: String) -> String { "\(section)/\(row)" }

    /// The steps of a row of a part.
    public func steps(section: String, row: String) -> [PlanStepButton] {
        rows[Self.key(section: section, row: row)] ?? []
    }
}

/// A plan step's button. Pressed, it goes through ``StudioActions/plan``.
public struct PlanStepButton: Equatable, Sendable, Identifiable {
    public let text: String
    public let voiceOver: String
    public let step: PlanStep
    /// The first step of the page, drawn as its primary button.
    public let isPrimary: Bool
    /// A person's step: sent with the session of the person signed in on this Mac.
    public let isPerson: Bool

    public init(text: String, voiceOver: String? = nil, step: PlanStep, isPrimary: Bool = false, isPerson: Bool = false) {
        self.text = text
        self.voiceOver = voiceOver ?? text
        self.step = step
        self.isPrimary = isPrimary
        self.isPerson = isPerson
    }

    public var id: String { text }
}

/// Which steps a page offers.
public enum PlanStepsPresenter {
    /// The steps of the plans' page or a plan's page; nil on every other page, and while the
    /// core is not running, which sends every write. `signedIn`: the person signed in on this
    /// Mac (CC-37), whose session a person's step goes with on a board of their organizations.
    public static func controls(_ place: Place, facts: PageView.Snapshot?, signedIn: SignedInPerson?, running: Bool) -> PlanControls? {
        guard running else { return nil }
        switch place {
        case .plans(let board):
            guard facts?.plans != nil else { return nil }
            return PlanControls(
                steps: [
                    PlanStepButton(
                        text: "New plan from Markdown…", voiceOver: "New plan from Markdown: a draft, which changes nothing until a person activates it",
                        step: .form(.newPlan(board)), isPrimary: true)
                ])
        case .plan(let board, _):
            guard let plan = facts?.plan else { return nil }
            return controls(plan, board: board, signedIn: signedIn)
        default:
            return nil
        }
    }

    /// What a person's steps say while nobody is signed in on this Mac for `board`: nobody at
    /// all, or a person who is not a member of its organization as of their sign-in.
    static func signInNote(_ board: BoardName, signedIn: SignedInPerson?) -> String {
        if let person = signedIn {
            return "You are signed in as \(person.email), who is not a member of \(board.tenant) as of that sign-in, "
                + "so CC takes none of this plan's person steps as you. Sign in again from \(AccountPresenter.menuSignedIn(person.email)) in CC's menu if that changed."
        }
        return "Sign in to activate or close a plan, check exit criteria, decide proposals, confirm finished work and settle holds: "
            + "\(AccountPresenter.menuSignIn) in CC's menu. Until then CC sends none of them."
    }

    static func controls(_ plan: PageView.Plan, board: BoardName, signedIn person: SignedInPerson?) -> PlanControls? {
        let signedIn = person?.belongs(to: board) == true
        guard plan.state != .closed else { return nil }
        let items = itemChoices(plan)
        var steps: [PlanStepButton] = []
        if plan.state == .draft, let rev = plan.rev {
            let write = PlanWrite(.activate(PlanActivate(plan: plan.id, baseRev: rev)), planTitle: plan.title)
            steps.append(
                PlanStepButton(
                    text: "Activate…", voiceOver: "Activate \(plan.id): a person's step", step: .confirm(ProposedWrite(board: board, plan: write)),
                    isPrimary: true, isPerson: true))
        }
        steps.append(
            PlanStepButton(
                text: "Change the plan…",
                voiceOver: plan.state == .active ? "Change the plan: a person's step" : "Change the plan",
                step: .change(board: board, plan: plan.id, title: plan.title), isPrimary: steps.isEmpty, isPerson: plan.state == .active))
        if plan.state == .active {
            steps.append(
                PlanStepButton(
                    text: "Close…", voiceOver: "Close \(plan.id): a person's step", step: .form(.close(board, plan: plan.id, title: plan.title)),
                    isPerson: true))
        }
        steps.append(PlanStepButton(text: "Propose a change…", step: .form(.propose(board, plan: plan.id, title: plan.title))))
        steps.append(
            PlanStepButton(
                text: "Link a task…", voiceOver: "Link a task to \(plan.id)", step: .form(.link(board, plan: plan.id, title: plan.title, items: items))))

        var rows: [String: [PlanStepButton]] = [:]
        // The holds: a person settles each, as the console offers it.
        for hold in plan.holds.rows {
            var settle = [
                PlanStepButton(
                    text: "Keep as unplanned", voiceOver: "Keep \(hold.taskId) in \(plan.id) as unplanned work: a person's step",
                    step: .confirm(
                        ProposedWrite(
                            board: board,
                            plan: PlanWrite(.linkPerson(PlanLink(task: hold.taskId, plan: plan.id)), planTitle: plan.title, taskTitle: hold.title))),
                    isPerson: true)
            ]
            if !items.isEmpty {
                settle.append(
                    PlanStepButton(
                        text: "Move…", voiceOver: "Move \(hold.taskId) onto an item: a person's step",
                        step: .form(.move(board, plan: plan.id, title: plan.title, task: hold.taskId, taskTitle: hold.title, items: items, person: true)),
                        isPerson: true))
            }
            settle.append(
                PlanStepButton(
                    text: "Take out of the plan", voiceOver: "Take \(hold.taskId) out of \(plan.id): a person's step",
                    step: .confirm(
                        ProposedWrite(
                            board: board,
                            plan: PlanWrite(
                                .unlinkPerson(PlanTaskRef(task: hold.taskId)), planTitle: plan.title, taskTitle: hold.title, detail: plan.id))),
                    isPerson: true))
            rows[PlanControls.key(section: "holds", row: "hold-\(hold.taskId)")] = settle
        }
        // The proposals: a person accepts one as it is, or rejects it with why.
        for proposal in plan.proposals.rows {
            let text = PagePresenter.listLines(proposal.text).joined(separator: " ")
            let accept = PlanWrite(
                .decide(PlanDecide(plan: plan.id, proposal: proposal.n, decision: .accept)), planTitle: plan.title, detail: text)
            rows[PlanControls.key(section: "proposals", row: "proposal-\(proposal.n)")] = [
                PlanStepButton(
                    text: "Accept as is", voiceOver: "Accept proposal \(proposal.n) as it is: a person's step",
                    step: .confirm(ProposedWrite(board: board, plan: accept)), isPerson: true),
                PlanStepButton(
                    text: "Reject…", voiceOver: "Reject proposal \(proposal.n), with why: a person's step",
                    step: .form(.reject(board, plan: plan.id, title: plan.title, proposal: proposal.n, text: text)), isPerson: true),
            ]
        }
        for phase in plan.phases.rows {
            // Finished work bound to an earlier text of its item: a person says it already satisfies it.
            for item in phase.items.rows {
                for task in item.tasks.rows where task.state == "Done" && !task.current {
                    let write = PlanWrite(
                        .confirm(PlanTaskRef(task: task.taskId)), planTitle: plan.title, taskTitle: task.title, detail: "#\(item.key) · \(item.text)")
                    rows[PlanControls.key(section: "phase-\(phase.key)", row: "\(item.key)-\(task.taskId)")] = [
                        PlanStepButton(
                            text: "Already satisfies it", voiceOver: "\(task.taskId) already satisfies item \(item.key): a person's step",
                            step: .confirm(ProposedWrite(board: board, plan: write)), isPerson: true)
                    ]
                }
            }
            // The exit criteria: a person checks each, by the board's hash of its text.
            for (index, criterion) in phase.exit.rows.enumerated() {
                guard let hash = criterion.hash else { continue }
                let checked = criterion.checkedBy != nil
                let write = PlanWrite(
                    .exit(PlanExit(plan: plan.id, phase: phase.key, hash: hash, checked: !checked)), planTitle: plan.title, detail: criterion.text)
                rows[PlanControls.key(section: "phase-\(phase.key)", row: "\(phase.key)-exit-\(index)")] = [
                    PlanStepButton(
                        text: checked ? "Uncheck…" : "Check…",
                        voiceOver: checked ? "Uncheck exit criterion \(index + 1): a person's step" : "Check exit criterion \(index + 1): a person's step",
                        step: .confirm(ProposedWrite(board: board, plan: write)), isPerson: true)
                ]
            }
        }
        // Unplanned work: moved onto an item, or taken out. Finished work is a person's to place.
        for task in plan.unplanned.rows {
            let finished = task.state == "Done" || task.state == "In Review"
            var place: [PlanStepButton] = []
            if !items.isEmpty {
                place.append(
                    PlanStepButton(
                        text: "Move…", voiceOver: "Move \(task.taskId) onto an item" + (finished ? ": a person's step" : ""),
                        step: .form(.move(board, plan: plan.id, title: plan.title, task: task.taskId, taskTitle: task.title, items: items, person: finished)),
                        isPerson: finished))
            }
            place.append(
                PlanStepButton(
                    text: "Take out of the plan", voiceOver: "Take \(task.taskId) out of \(plan.id)",
                    step: .confirm(
                        ProposedWrite(
                            board: board,
                            plan: PlanWrite(.unlink(PlanTaskRef(task: task.taskId)), planTitle: plan.title, taskTitle: task.title, detail: plan.id)))))
            rows[PlanControls.key(section: "unplanned", row: "unplanned-\(task.taskId)")] = place
        }
        let offersPerson = steps.contains(where: \.isPerson) || rows.values.contains { $0.contains(where: \.isPerson) }
        return PlanControls(steps: steps, rows: rows, note: offersPerson && !signedIn ? signInNote(board, signedIn: person) : nil)
    }

    /// The items a task can be put on, as the page read them.
    public static func itemChoices(_ plan: PageView.Plan) -> [PlanItemChoice] {
        plan.phases.rows.flatMap { phase in
            phase.items.rows.map { PlanItemChoice(key: $0.key, text: $0.text, phase: phase.heading) }
        }
    }
}
