import CCBoardView
import Foundation

// The moves a task's page offers (CC-40), by the state the board holds it in, as the board's
// transitions allow them (apps/api/src/gate.ts, TRANSITIONS): Cancel from Triage; Start work
// and Cancel from Todo; Hand in, Renew, Pause and Cancel from In Progress; Send back and
// Close, and Check on each criterion, from In Review, the review. Done and Canceled are final
// and offer none. Each button proposes its one move, which the confirmation sheet shows and
// sends only once the person confirmed it behind Touch ID or the Mac's password. A reviewer's
// check and close go as the person signed in on this Mac (CC-37), when they belong to the
// board's organization, and wait for one otherwise. None starts a session, types into
// anything, or proposes the next task.

/// How a decision's button stands among the others on its row (CC-40).
public enum DecisionEmphasis: String, Sendable {
    /// The move the state is for: Approve, Start work, Hand in, Close.
    case primary
    case outline
    /// A move that ends the task: Cancel.
    case danger
}

extension PagePresenter {
    /// The part of a task's page that moves it, while the app can send a move: nil on a final
    /// state, which offers none, and while the core does not run. `reviewer`: who a reviewer's
    /// move goes as, the person signed in, or nobody yet (the paired Mac, which cannot).
    static func moves(
        _ task: PageView.TaskPage, board: BoardName, context: StudioContext, reviewer: ProposedWrite.Decider = .pairedMac
    ) -> PageSection? {
        let steps = steps(task)
        guard !steps.isEmpty else { return nil }
        let buttons = steps.map { moveButton($0, task: task, board: board, context: context, reviewer: reviewer) }
        let row = PageRow(
            id: "moves", eyebrow: task.state, title: movesTitle(task), lines: movesLines(task, reviewer: reviewer),
            voiceOver: "\(task.id) is \(task.state). \(movesTitle(task)) " + movesLines(task, reviewer: reviewer).joined(separator: " "),
            decisions: buttons)
        return PageSection(id: "moves", title: "Move this task", blocks: [.rows([row])])
    }

    /// The moves a state allows, in the order the row shows them: the move the state is for first.
    static func steps(_ task: PageView.TaskPage) -> [TaskMove.Step] {
        switch task.state {
        case "Triage": [.cancel]
        case "Todo": [.start, .cancel]
        case "In Progress":
            // A grant the board said is gone cannot be renewed: the board would refuse it.
            if case .noGrant = task.grant { [.handIn, .pause, .cancel] } else { [.handIn, .renew, .pause, .cancel] }
        case "In Review": [.close, .sendBack]
        default: []
        }
    }

    /// What the row says the state is for.
    static func movesTitle(_ task: PageView.TaskPage) -> String {
        switch task.state {
        case "Triage": "Scoped on the board, it moves to Todo."
        case "Todo": "Ready to start."
        case "In Progress": "Under way."
        case "In Review": "Waiting for review."
        default: task.state
        }
    }

    /// What the row says each move does, in a line or two.
    static func movesLines(_ task: PageView.TaskPage, reviewer: ProposedWrite.Decider = .pairedMac) -> [String] {
        switch task.state {
        case "Triage":
            return ["Cancel it if it is not wanted: the reason is all anyone will find later."]
        case "Todo":
            let branch = task.branch.map { "on \($0)" } ?? "on the branch the gate names"
            return ["Starting it moves it to In Progress \(branch) and issues its grant. CC starts no session: start it yourself."]
        case "In Progress":
            return ["Hand it in with the final report as the note. Renew gives its grant the gate's time again, on a board with one member."]
        case "In Review":
            let who =
                reviewer.email.map { "You check and close it as \($0), with your own session." }
                ?? "Checking and closing are a reviewer's acts, for a person signed in: \(AccountPresenter.menuSignIn) in CC's menu."
            return ["Check each criterion below, then close it with the evidence, or send it back with what has to change. \(who)"]
        default:
            return []
        }
    }

    /// One move's button: it opens the confirmation sheet, and sends nothing itself.
    static func moveButton(
        _ step: TaskMove.Step, task: PageView.TaskPage, board: BoardName, context: StudioContext, reviewer: ProposedWrite.Decider = .pairedMac
    ) -> DecisionButton {
        let text = WriteSheetPresenter.confirmText(step)
        let emphasis: DecisionEmphasis
        switch step {
        case .start, .handIn, .close: emphasis = .primary
        case .cancel: emphasis = .danger
        case .pause, .renew, .sendBack, .check: emphasis = .outline
        }
        return DecisionButton(
            text: text, voiceOver: "\(text), \(task.id). \(opens(step, reviewer: reviewer))",
            write: ProposedWrite(board: board, move: move(step, task: task, context: context), decider: reviewer), emphasis: emphasis)
    }

    /// What a move's button says it opens, for VoiceOver: a reviewer's says as whom.
    static func opens(_ step: TaskMove.Step, reviewer: ProposedWrite.Decider) -> String {
        guard step.isReviewers else { return "Opens a sheet to confirm it with \(WriteSheetPresenter.confirmation) first" }
        guard let email = reviewer.email else { return "Opens a sheet that says to sign in first: a person signed in on this Mac does it" }
        return "Opens a sheet to confirm it as \(email) with \(WriteSheetPresenter.confirmation) first"
    }

    /// The move of `step`, with what the page read of the task that its sheet says.
    static func move(_ step: TaskMove.Step, task: PageView.TaskPage, context: StudioContext) -> TaskMove {
        var facts = TaskMove.Context(locale: context.locale, timeZone: context.timeZone)
        facts.branch = task.grantDetails?.branch ?? task.branch
        if step == .start {
            facts.branch = TaskMove.derivedBranch(id: task.id, title: task.title, mode: task.mode, branch: task.branch)
        }
        if case .granted(let expires, let zones) = task.grant {
            facts.grantEnds = ([expires] + zones.rows.map(\.expires)).compactMap { $0.flatMap(PairingPresenter.date) }.min()
        }
        if let gate = task.qualityGate, !gate.isEmpty, gate != "none" { facts.qualityGate = gate }
        facts.criteria = task.criteria.rows.count + task.criteria.leftOut
        facts.checked = task.criteria.rows.filter { $0.checkedBy != nil }.count
        if case .check(let n, _) = step {
            facts.criterion = task.criteria.rows.enumerated().first { place(of: $0.element, at: $0.offset) == n }?.element.text
        }
        return TaskMove(step: step, task: task.id, title: task.title, state: task.state, context: facts)
    }

    /// A criterion's place on the board, from 1, which a check names.
    static func place(of criterion: PageView.Criterion, at row: Int) -> Int {
        criterion.n ?? row + 1
    }

    /// Check, or Uncheck, on a criterion of a task in review: a reviewer's act, as the person
    /// signed in on this Mac, which the sheet says waits for one while nobody is. None on a task
    /// in any other state.
    static func criterionChecks(
        _ task: PageView.TaskPage, criterion: PageView.Criterion, at row: Int, board: BoardName, context: StudioContext,
        reviewer: ProposedWrite.Decider = .pairedMac
    ) -> [DecisionButton] {
        guard task.state == "In Review" else { return [] }
        let checked = criterion.checkedBy == nil
        let n = place(of: criterion, at: row)
        let step = TaskMove.Step.check(criterion: n, checked: checked)
        let text = WriteSheetPresenter.confirmText(step)
        return [
            DecisionButton(
                text: text,
                voiceOver: "\(text) criterion \(n) of \(task.id). \(opens(step, reviewer: reviewer))",
                write: ProposedWrite(board: board, move: move(step, task: task, context: context), decider: reviewer), emphasis: .outline)
        ]
    }
}
