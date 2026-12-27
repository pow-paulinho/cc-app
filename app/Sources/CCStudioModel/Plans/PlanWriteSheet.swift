import CCBoardView
import Foundation

// The confirmation sheet of a plan's write (CC-39): what the write is, where it goes and who
// the board records, then where the confirmation is. The same sheet as a decision's (CC-29),
// with the plan's facts. A person's write names the person signed in for the board (CC-37),
// whose session it goes with; without one, it says so, offers no confirm button, and sends
// nothing.

extension WriteSheetPresenter {
    static func planSheet(_ write: ProposedWrite, recorder: String?, state: WriteConfirmationState) -> WriteSheet {
        guard case .plan(let plan) = write.kind else { preconditionFailure("not a plan's write") }
        let words = PlanSheetWords(plan, board: write.board)
        var facts = [PageFact(label: "Board", value: write.board.description), PageFact(label: "Action", value: words.action)]
        facts += words.facts
        // A person's step names the person signed in for the board (CC-37), whom the board records.
        let email = plan.fields.isPerson ? write.decider.email : nil
        facts.append(
            PageFact(
                label: "Recorded as",
                value: !plan.fields.isPerson
                    ? planRecorded(recorder, board: write.board)
                    : email.map { "\($0), signed in on this Mac: you, with your own session, never this Mac's key" }
                        ?? "The person signed in on this Mac, never this Mac's key"))
        let lede =
            !plan.fields.isPerson
            ? "CC sends this to \(write.board) once, after \(confirmation). Nothing is sent before."
            : email.map { "A person's step: CC sends it to \(write.board) once, as \($0), with your own session, after \(confirmation). Nothing is sent before." }
                ?? "A person's step: CC sends it to \(write.board) once, with the session of the person signed in on this Mac, after \(confirmation). Nothing is sent before."
        let status = planStatus(write, words: words, state: state)
        let isOver = [.done, .refused, .failed].contains(state.kind)
        let waits = state == .signIn
        return WriteSheet(
            title: words.title, lede: lede, facts: facts, status: status, confirm: isOver || waits ? nil : words.confirm,
            cancel: isOver || waits ? "Close" : "Cancel", isBusy: state == .authenticating || state == .sending,
            canCancel: state != .sending, voiceOver: status.map { [$0.text, $0.detail].compactMap { $0 }.joined(separator: " ") } ?? "")
    }

    /// Who the board records for a write with the machine key: whoever paired this Mac.
    static func planRecorded(_ recorder: String?, board: BoardName) -> String {
        guard let recorder else { return "Whoever paired this Mac with \(board): the board records the key's pairer" }
        return "\(recorder): who paired this Mac with \(board)"
    }

    static func planStatus(_ write: ProposedWrite, words: PlanSheetWords, state: WriteConfirmationState) -> WriteSheetStatus? {
        let board = write.board.description
        switch state {
        case .ready(let note):
            return note.map { WriteSheetStatus(tone: .warning, text: $0, detail: nil) }
        case .signIn:
            return WriteSheetStatus(
                tone: .warning, text: "Sign in to \(words.signIn). Nothing was sent.",
                detail:
                    "CC sends a person's step with the session of a member of \(write.board.tenant) signed in on this Mac, never with this Mac's key. "
                    + "To sign in: \(AccountPresenter.menuSignIn) in CC's menu.")
        case .authenticating:
            return WriteSheetStatus(tone: .busy, text: "Waiting for \(confirmation)…", detail: nil)
        case .sending:
            return WriteSheetStatus(tone: .busy, text: "Sending to \(board)…", detail: nil)
        case .done(_, let made):
            var detail = ["The page shows it after the board's next read."]
            for failure in made?.failed ?? [] {
                detail.append("\(failure.taskId): \(failure.message)")
            }
            return WriteSheetStatus(tone: made?.failed.isEmpty == false ? .warning : .success, text: words.done(board: board, made: made), detail: detail.joined(separator: "\n"))
        case .refused(let http, let message):
            // A person's session the board no longer takes (CC-37): this Mac is signed out.
            if http == 401, let email = write.decider.email {
                return WriteSheetStatus(
                    tone: .danger, text: "\(board) no longer takes the session of \(email) on this Mac: sign in again to \(words.signIn).",
                    detail: message)
            }
            return WriteSheetStatus(tone: .danger, text: "\(board) refused it, in its words:", detail: message)
        case .failed(let message, let sent):
            return WriteSheetStatus(
                tone: sent ? .warning : .danger, text: sent ? "No answer came back that CC can read." : "Nothing was sent.",
                detail: message)
        // CC-41: a change of an owner's administration, and a credential made, are its own
        // sheet's (AdminSheet.swift): never a plan's.
        // CC-62: cycle's end is a move's, never a plan's.
        case .cancelled, .changed, .made, .ran:
            return nil
        }
    }
}

/// The words of a plan's write on its sheet.
struct PlanSheetWords {
    let title: String
    let action: String
    let confirm: String
    /// After 'Sign in to'.
    let signIn: String
    let facts: [PageFact]
    /// What the board did, once it did it.
    private let doneLine: (_ board: String, _ made: WriteMade?) -> String

    func done(board: String, made: WriteMade?) -> String { doneLine(board, made) }

    init(_ write: PlanWrite, board: BoardName) {
        let plan = write.plan.map { id in write.planTitle.map { "\(id) · \($0)" } ?? id }
        let task = write.task.map { id in write.taskTitle.map { "\(id) · \($0)" } ?? id }
        var facts: [PageFact] = []
        if let plan { facts.append(PageFact(label: "Plan", value: plan)) }
        switch write.fields {
        case .create(let create):
            title = "Make a draft plan?"
            action = "Make a draft plan from your Markdown"
            confirm = "Create draft"
            signIn = "make a plan"
            let lines = create.markdown.split(separator: "\n", omittingEmptySubsequences: false).count
            facts.append(PageFact(label: "Title", value: create.title ?? "Taken from the Markdown's first heading"))
            facts.append(
                PageFact(label: "Markdown", value: "\(lines) \(lines == 1 ? "line" : "lines"), sent as you wrote it"))
            facts.append(PageFact(label: "Becomes", value: "A draft: it changes nothing until a person activates it"))
            doneLine = { board, made in made?.plan.map { "\(board) made the draft \($0)." } ?? "\(board) made the draft." }
        case .change(let change), .changePerson(let change):
            let person = write.fields.isPerson
            title = "Change \(change.plan)?"
            action = person ? "Change the plan, with your choices for each task it touches" : "Change the draft"
            confirm = "Apply"
            signIn = "change \(change.plan)"
            facts.append(PageFact(label: "Against", value: "r\(change.baseRev), the revision you read", voiceOver: "Against revision \(change.baseRev), the revision you read"))
            if !write.preview.isEmpty {
                facts.append(PageFact(label: "What it does", value: write.preview.joined(separator: "\n")))
            }
            if let decisions = change.decisions, !decisions.isEmpty {
                facts.append(
                    PageFact(
                        label: "Your choices",
                        value: decisions.map { "\($0.task): \(PlanSheetWords.choice($0))" }.joined(separator: "\n")))
            }
            facts.append(PageFact(label: "Why", value: change.note ?? "None given"))
            doneLine = { board, made in
                made?.rev.map { "\(board) changed \(change.plan): it is at r\($0)." } ?? "\(board) changed \(change.plan)."
            }
        case .propose(let propose):
            title = "Propose a change to \(propose.plan)?"
            action = "Propose a change, for a person to decide"
            confirm = "Propose"
            signIn = "propose"
            facts.append(PageFact(label: "Proposal", value: propose.text))
            doneLine = { board, made in made?.proposal.map { "\(board) opened proposal #\($0)." } ?? "\(board) opened the proposal." }
        case .link(let link), .linkPerson(let link):
            let to = link.item.map { "\(link.plan)#\($0)" + (write.detail.map { " · \($0)" } ?? "") } ?? "\(link.plan), as unplanned work"
            title = link.item.map { "Put \(link.task) on \(link.plan)#\($0)?" } ?? "Put \(link.task) in \(link.plan)?"
            action = write.fields.isPerson ? "Settle where the task stands in the plan" : "Link the task to the plan"
            confirm = link.item == nil ? "Keep as unplanned" : "Put it there"
            signIn = "settle \(link.task)'s place in \(link.plan)"
            if let task { facts.append(PageFact(label: "Task", value: task)) }
            facts.append(PageFact(label: "To", value: to))
            doneLine = { board, _ in "\(board) put \(link.task) \(link.item.map { "on \(link.plan)#\($0)" } ?? "in \(link.plan)")." }
        case .unlink(let ref), .unlinkPerson(let ref):
            title = "Take \(ref.task) out of its plan?"
            action = "Take the task out of its plan"
            confirm = "Take out"
            signIn = "settle \(ref.task)'s hold"
            if let task { facts.append(PageFact(label: "Task", value: task)) }
            if let from = write.detail { facts.append(PageFact(label: "From", value: from)) }
            facts.append(PageFact(label: "Becomes", value: "A task on no plan: it stays on the board"))
            doneLine = { board, _ in "\(board) took \(ref.task) out of its plan." }
        case .activate(let activate):
            title = "Activate \(activate.plan)?"
            action = "Activate the draft: it becomes the plan"
            confirm = "Activate"
            signIn = "activate \(activate.plan)"
            facts.append(PageFact(label: "Revision", value: "r\(activate.baseRev), the draft you read", voiceOver: "Revision \(activate.baseRev), the draft you read"))
            facts.append(PageFact(label: "Becomes", value: "The plan: the work it puts on its items counts as confirmed, as the page shows it"))
            doneLine = { board, _ in "\(board) activated \(activate.plan)." }
        case .close(let close):
            title = "Close \(close.plan)?"
            action = close.outcome == .achieved ? "Close the plan as achieved" : "Close the plan as abandoned"
            confirm = "Close plan"
            signIn = "close \(close.plan)"
            facts.append(PageFact(label: "Outcome", value: close.outcome == .achieved ? "Achieved" : "Abandoned"))
            facts.append(PageFact(label: "Summary", value: close.summary ?? "None written"))
            facts.append(PageFact(label: "Becomes", value: "History: tasks still open stay on the board, outside any plan"))
            doneLine = { board, _ in "\(board) closed \(close.plan)." }
        case .exit(let exit):
            title = exit.checked ? "Check this exit criterion?" : "Uncheck this exit criterion?"
            action = exit.checked ? "Check an exit criterion, as yourself" : "Uncheck an exit criterion"
            confirm = exit.checked ? "Check" : "Uncheck"
            signIn = exit.checked ? "check an exit criterion" : "uncheck an exit criterion"
            if let criterion = write.detail { facts.append(PageFact(label: "Exit criterion", value: criterion)) }
            doneLine = { board, _ in exit.checked ? "\(board) recorded the check." : "\(board) took the check off." }
        case .decide(let decide):
            let accept = decide.decision == .accept
            title = accept ? "Accept proposal #\(decide.proposal)?" : "Reject proposal #\(decide.proposal)?"
            action = accept ? "Accept the proposal as it is" : "Reject the proposal"
            confirm = accept ? "Accept" : "Reject"
            signIn = accept ? "accept proposal #\(decide.proposal)" : "reject proposal #\(decide.proposal)"
            if let text = write.detail { facts.append(PageFact(label: "Proposal", value: "#\(decide.proposal) · \(text)")) }
            if let reason = decide.reason { facts.append(PageFact(label: "Why not", value: reason)) }
            doneLine = { board, _ in "\(board) \(accept ? "accepted" : "rejected") proposal #\(decide.proposal)." }
        case .confirm(let ref):
            title = "Confirm \(ref.task)'s work?"
            action = "Confirm the finished work satisfies its item as it reads now"
            confirm = "Confirm"
            signIn = "confirm \(ref.task)'s work"
            if let task { facts.append(PageFact(label: "Task", value: task)) }
            if let item = write.detail { facts.append(PageFact(label: "Item", value: item)) }
            doneLine = { board, _ in "\(board) confirmed \(ref.task) against its item." }
        }
        self.facts = facts
    }

    /// What a person chose for a task, as the console words it.
    static func choice(_ decision: PlanDecision) -> String {
        let words = PagePresenter.consequence(decision.consequence)
        return decision.to.map { "\(words), to #\($0)" } ?? words
    }
}
