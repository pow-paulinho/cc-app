import CCBoardView
import Foundation

// The confirmation sheet of a move of a task (CC-40): what the move is, where it goes, what
// it does to the grant, the fields the board requires, and the name it records; then where
// the confirmation is, and how the move ended, the board's refusal in its own words. In the
// console's words where it has them (apps/dashboard TaskDetail.vue, TaskCloseDialog.vue).

/// One field of the sheet: a reason, a note, a branch, a folder, the evidence or an override.
public struct WriteSheetField: Equatable, Sendable, Identifiable {
    public let key: TaskMove.Field
    /// 'Why is it pausing?'
    public let label: String
    /// What was typed so far.
    public let text: String
    public let placeholder: String
    /// Under the field: what it asks for, or what is wrong with what was typed.
    public let hint: String
    /// What was typed is wrong: the hint names the fix.
    public let isWrong: Bool
    /// Several lines: a note, the evidence's links.
    public let isMultiline: Bool
    public let isRequired: Bool
    /// Off while Touch ID is asked or the move is on its way, once it ended, and while the
    /// move waits for a person to sign in.
    public let isEnabled: Bool
    /// What VoiceOver reads for the field: its label, and that it is required.
    public let voiceOver: String

    public var id: String { key.rawValue }
}

extension WriteSheetPresenter {
    /// The sheet for a move of a task in a state. `recorder`: the name the board recorded for
    /// this board's last write from this Mac, when the app has learned it.
    static func moveSheet(_ write: ProposedWrite, recorder: String?, state: WriteConfirmationState) -> WriteSheet {
        guard case .move(let move) = write.kind else { preconditionFailure("not a move") }
        // CC-62, CC-83: a close, a send-back or a hand-in looked for, or run, as cycle in the
        // task's own worktree has its own words (TaskMoveWaySheet.swift).
        if let sheet = cycleSheet(write, move: move, recorder: recorder, state: state) { return sheet }
        let board = write.board
        // A reviewer's move goes as the person signed in on this Mac (CC-37), and waits for one,
        // as a cancel the board takes only from a person does (CC-74).
        let asPerson = move.context.asPerson
        let waitsForAPerson = (move.step.isReviewers || asPerson) && write.decider == .pairedMac
        let isOver = [.done, .refused, .failed, .ran].contains(state.kind)
        let isReady = state.kind == .ready
        var facts = [PageFact(label: "Board", value: board.description)]
        facts.append(PageFact(label: "Task", value: move.title.map { "\(move.task) · \($0)" } ?? move.task))
        facts += moveFacts(move)
        facts += boardWayFacts(move, board: board)  // CC-62: why it goes to the board, not as cycle
        facts.append(PageFact(label: "Recorded as", value: recordedAs(write, recorder: recorder)))

        let fields = move.fields.map { field(for: $0, of: move, isEnabled: isReady && !waitsForAPerson) }
        let status =
            waitsForAPerson && asPerson && state.kind == .signIn
            ? cancelSignIn(write, move: move) : waitsForAPerson && isReady ? signIn(move) : moveStatus(write, move: move, state: state)
        let lede: String
        if waitsForAPerson && asPerson {
            lede = "\(board) takes this cancel only from a person signed in, never from this Mac's key, and it changed nothing."
        } else if waitsForAPerson {
            lede = "\(action(move.step).uppercasedFirst) is a reviewer's act: the board takes it from a person signed in, never from this Mac's key."
        } else if let email = write.decider.email {
            lede = "CC sends this to \(board) once, as \(email), after \(confirmation). Nothing is sent before."
        } else {
            lede = "CC sends this to \(board) once, after \(confirmation). Nothing is sent before."
        }
        return WriteSheet(
            title: title(move), lede: lede, facts: facts, status: status,
            confirm: isOver || waitsForAPerson ? nil : confirmText(move.step),
            cancel: isOver || waitsForAPerson ? "Close" : (move.step == .cancel ? "Keep the task" : "Cancel"),
            isBusy: state == .authenticating || state == .sending, canCancel: state != .sending,
            // CC-62, CC-83: while nothing else is said, that a close, a send-back or a hand-in goes to the board, and why.
            voiceOver: status.map { [$0.text, $0.detail].compactMap { $0 }.joined(separator: " ") } ?? boardWayVoiceOver(move, board: board),
            fields: fields, canConfirm: write.canConfirm)
    }

    /// 'Start CC-5?'
    static func title(_ move: TaskMove) -> String {
        switch move.step {
        case .start: "Start \(move.task)?"
        case .pause: "Pause \(move.task)?"
        case .cancel: "Cancel \(move.task)?"
        case .handIn: "Hand in \(move.task)?"
        case .renew: "Renew the grant of \(move.task)?"
        case .sendBack: "Send back \(move.task)?"
        case .check(let criterion, let checked): "\(checked ? "Check" : "Uncheck") criterion \(criterion) of \(move.task)?"
        case .close: "Close \(move.task)?"
        }
    }

    /// The confirm button's words: the console's, for each move.
    public static func confirmText(_ step: TaskMove.Step) -> String {
        switch step {
        case .start: "Start work"
        case .pause: "Pause"
        case .cancel: "Cancel task"
        case .handIn: "Hand in for review"
        case .renew: "Renew grant"
        case .sendBack: "Send back"
        case .check(_, let checked): checked ? "Check" : "Uncheck"
        case .close: "Close the task"
        }
    }

    /// What the move does, as a sentence's start: 'Starting CC-5'.
    static func action(_ step: TaskMove.Step) -> String {
        switch step {
        case .start: "starting a task"
        case .pause: "pausing a task"
        case .cancel: "canceling a task"
        case .handIn: "handing in"
        case .renew: "renewing a grant"
        case .sendBack: "sending work back"
        case .check: "checking a criterion"
        case .close: "closing"
        }
    }

    /// The move's own facts: what it moves, and what it does to the grant.
    static func moveFacts(_ move: TaskMove) -> [PageFact] {
        let context = move.context
        let branch = context.branch.map { "on \($0)" } ?? "on its branch"
        switch move.step {
        case .start:
            return [
                PageFact(label: "Move", value: "\(move.state) → In Progress"),
                PageFact(label: "Gate", value: "Checks the spec, the owner's approvals and the plan, then issues a grant on the branch below."),
                PageFact(label: "Session", value: "CC starts none and types into nothing: start it yourself, on this branch."),
            ]
        case .pause:
            return [
                PageFact(label: "Move", value: "\(move.state) → Todo"),
                PageFact(label: "Grant", value: "Goes back to the board. The work stays \(branch)."),
            ]
        case .cancel:
            var facts = [PageFact(label: "Move", value: "\(move.state) → Canceled")]
            if move.state == "In Progress" { facts.append(PageFact(label: "Grant", value: "Goes back to the board. The work stays \(branch).")) }
            facts.append(PageFact(label: "After", value: "Canceled is final: nothing moves out of it."))
            return facts
        case .handIn:
            return [
                PageFact(label: "Move", value: "\(move.state) → In Review"),
                PageFact(label: "Grant", value: "Goes back to the board at the hand-in."),
                PageFact(label: "Note", value: "Kept on the ticket, for whoever reviews it."),
            ]
        case .renew:
            var facts = [PageFact(label: "Move", value: "None: \(move.task) stays In Progress")]
            let now = context.grantEnds.map { "Valid until \(time($0, context)). " } ?? ""
            facts.append(PageFact(label: "Grant", value: "\(now)Renewed, it gets the gate's time again, its zones unchanged."))
            facts.append(PageFact(label: "Where", value: "Only on a board with one member: on any other, the board refuses it."))
            return facts
        case .sendBack:
            return [
                PageFact(label: "Move", value: "\(move.state) → In Progress"),
                PageFact(label: "Gate", value: "Runs again, and issues a new grant \(branch)."),
            ]
        case .check(let criterion, let checked):
            return [
                PageFact(label: "Criterion", value: "\(criterion). \(context.criterion ?? "")".trimmingCharacters(in: .whitespaces)),
                PageFact(label: "Now", value: checked ? "Not checked" : "Checked"),
            ]
        case .close:
            var facts = [
                PageFact(label: "Move", value: "\(move.state) → Done"),
                PageFact(label: "Criteria", value: "\(context.checked) of \(context.criteria) checked"),
            ]
            var gate = "Checks the hand-in's recorded diff against what the task declared, and a merge GitHub confirmed"
            if let quality = context.qualityGate { gate += ", and asks for evidence of the \(quality)" }
            facts.append(PageFact(label: "Closing gate", value: gate + "."))
            return facts
        }
    }

    /// One field of the sheet, in the console's words where it has them.
    static func field(for key: TaskMove.Field, of move: TaskMove, isEnabled: Bool) -> WriteSheetField {
        let label: String
        let placeholder: String
        let hint: String
        switch key {
        case .reason:
            switch move.step {
            case .cancel:
                label = "Why is this being dropped?"
                placeholder = "Marketing pulled the campaign"
                hint = "One line. It is the only thing anyone will find later."
            case .sendBack:
                label = "What has to change before it can pass?"
                placeholder = "The banner does not dismiss on mobile"
                hint = "One line, recorded with the send-back and the new grant."
            default:
                label = "Why is it pausing?"
                placeholder = "Waiting on the design review"
                hint = "One line: what it waits for. The board records it with the move."
            }
        case .note:
            label = "Hand-in note"
            placeholder = "## Done\n…\n## Verification\n…\n## Criteria\n…"
            hint = "The final report, under \"## Done\", \"## Verification\" and \"## Criteria\". Control-Tab leaves the field."
        case .branch:
            let derived = move.context.branch ?? "the one it derives"
            label = "Branch"
            placeholder = derived
            hint = "The branch the session will use: the grant binds it. Empty, the gate binds \(derived)."
        case .checkout:
            label = "Checkout (optional)"
            placeholder = "/Users/you/cc-app"
            hint = "The folder the session works in: the grant names it as its holder."
        case .evidence:
            label = "Evidence (links, one or more)"
            placeholder = "https://… the capture or the PR"
            hint =
                move.context.qualityGate.map { "The quality gate is \"\($0)\": give a link to its evidence. One link a line." }
                ?? "One link a line, if there is any."
        case .override:
            label = "Override, signed with your name"
            placeholder = "Why the closing gate's refusal does not stand"
            hint = "The closing gate asked for one: at least four words. The record keeps it as an override, never as a pass."
        }
        let problem = move.problem(key)
        let required = move.isRequired(key)
        return WriteSheetField(
            key: key, label: label, text: move.text(of: key), placeholder: placeholder, hint: problem ?? hint, isWrong: problem != nil,
            isMultiline: key == .note || key == .evidence, isRequired: required, isEnabled: isEnabled,
            voiceOver: required ? "\(label), required" : label)
    }

    /// The name the board records for a move from this Mac's key: whoever paired it.
    static func recordedForMove(_ recorder: String?, board: BoardName) -> String {
        guard let recorder else {
            return "Whoever paired this Mac with \(board). CC does not know their address: the board does not say it when a Mac is paired."
        }
        return "\(recorder): who paired this Mac with \(board)"
    }

    /// Who a move is recorded as: whoever paired this Mac, for a move of its key; the person
    /// signed in, for a reviewer's and a cancel the board takes only from a person (CC-74), or
    /// nobody yet.
    static func recordedAs(_ write: ProposedWrite, recorder: String?) -> String {
        guard case .move(let move) = write.kind, move.step.isReviewers || move.context.asPerson else {
            return recordedForMove(recorder, board: write.board)
        }
        guard let email = write.decider.email else { return signedIn(write.board) }
        return "\(email): you, with your own session"
    }

    /// Who a reviewer's move is recorded as while nobody who can make it is signed in.
    static func signedIn(_ board: BoardName) -> String {
        "A person of \(board.tenant) signed in on this Mac, with their own session. None is signed in."
    }

    /// What a reviewer's move says while nobody is signed in on this Mac: it sends nothing.
    static func signIn(_ move: TaskMove) -> WriteSheetStatus {
        let what: String
        switch move.step {
        case .check: what = "check the criteria of \(move.task)"
        default: what = "close \(move.task)"
        }
        return WriteSheetStatus(
            tone: .warning, text: "Sign in to \(what).",
            detail:
                "The board refuses \(action(move.step)) to a paired Mac's key, so CC sends nothing until a person of the board's organization is signed in on this Mac: \(AccountPresenter.menuSignIn) in CC's menu."
        )
    }

    /// What a cancel says once the board refused it with this Mac's key as a person's to make,
    /// while nobody who can make it is signed in (CC-74): the board's words, and how to sign in.
    /// It sends nothing.
    static func cancelSignIn(_ write: ProposedWrite, move: TaskMove) -> WriteSheetStatus {
        WriteSheetStatus(
            tone: .warning,
            text:
                "\(write.board) takes this cancel only from a person. Sign in to cancel \(move.task): \(AccountPresenter.menuSignIn) in CC's menu, then cancel it again.",
            detail: move.context.refusal)
    }

    /// What a cancel says once the board refused it with this Mac's key as a person's to make,
    /// with a person signed in for the board (CC-74): the board's words, and that it goes as them
    /// only once they confirm it again.
    static func cancelAsPerson(_ write: ProposedWrite, move: TaskMove, refusal: String) -> WriteSheetStatus {
        let who = write.decider.email.map { " as \($0)" } ?? ""
        return WriteSheetStatus(
            tone: .warning,
            text:
                "\(write.board) takes this cancel only from a person, in its words below. To cancel \(move.task)\(who), with your own session, confirm it again: nothing has changed yet.",
            detail: refusal)
    }

    /// What a close says once the closing gate refused it for files that avoided the hook: the
    /// board's words, and that an override lets it through, signed with the person's name.
    static func asksForOverride(_ write: ProposedWrite, refusal: String) -> WriteSheetStatus {
        WriteSheetStatus(
            tone: .warning,
            text: "\(write.board)'s closing gate refused it, in its words. To close it anyway, give an override: it is signed with your name, and the record keeps it as one.",
            detail: refusal)
    }

    /// Where the confirmation of a move is, and how it ended.
    static func moveStatus(_ write: ProposedWrite, move: TaskMove, state: WriteConfirmationState) -> WriteSheetStatus? {
        // CC-74: the board took this cancel only from a person: its words, until the person confirms it again.
        if case .ready(nil) = state, move.context.asPerson, let refusal = move.context.refusal {
            return cancelAsPerson(write, move: move, refusal: refusal)
        }
        // The closing gate asked for an override (CC-40): its words, until the person types one or closes the sheet.
        if case .ready(nil) = state, let refusal = move.context.refusal { return asksForOverride(write, refusal: refusal) }
        // A session the board no longer takes (CC-37): this Mac is signed out.
        if case .refused(401, let message) = state, let email = write.decider.email {
            return WriteSheetStatus(
                tone: .danger, text: "\(write.board) no longer takes the session of \(email) on this Mac: sign in again to do this.",
                detail: message)
        }
        guard case .done(let recordedBy, let made) = state else { return status(write, state: state) }
        let board = write.board.description
        let task = move.task
        // A reviewer's move is recorded as the person it went as (CC-37).
        let by = (recordedBy ?? write.decider.email).map { ", recorded as \($0)" } ?? ""
        let next = "The page shows it after the board's next read."
        let branch = made?.branch ?? move.context.branch
        let ends = made?.expires.flatMap(PairingPresenter.date).map { "The grant is valid until \(time($0, move.context))." }
        switch move.step {
        case .start:
            return WriteSheetStatus(
                tone: .success, text: "\(board) started \(task)\(branch.map { " on \($0)" } ?? "")\(by).",
                detail: [ends, "CC starts no session: start it yourself, on this branch."].compactMap { $0 }.joined(separator: " "))
        case .pause:
            return WriteSheetStatus(tone: .success, text: "\(board) paused \(task): it is in Todo, and its grant went back.", detail: next)
        case .cancel:
            // CC-74: a cancel the board took only from a person is recorded as them.
            return WriteSheetStatus(tone: .success, text: "\(board) canceled \(task)\(move.context.asPerson ? by : "").", detail: next)
        case .handIn:
            let kept = made?.noteKept == false ? "The board moved it, but did not keep the note. " : ""
            return WriteSheetStatus(tone: made?.noteKept == false ? .warning : .success, text: "\(board) took the hand-in: \(task) is In Review.", detail: kept + next)
        case .renew:
            return WriteSheetStatus(tone: .success, text: "\(board) renewed the grant of \(task).", detail: ends ?? next)
        case .sendBack:
            return WriteSheetStatus(
                tone: .success, text: "\(board) sent \(task) back: it is In Progress again\(branch.map { ", on \($0)" } ?? "")\(by).",
                detail: ends ?? next)
        case .check(let criterion, let checked):
            return WriteSheetStatus(tone: .success, text: "\(board) \(checked ? "checked" : "unchecked") criterion \(criterion) of \(task)\(by).", detail: next)
        case .close:
            return WriteSheetStatus(tone: .success, text: "\(board) closed \(task): it is Done\(by).", detail: next)
        }
    }

    /// 'Dec 25, 2026 at 6:00 PM', in the page's locale and time zone.
    static func time(_ date: Date, _ context: TaskMove.Context) -> String {
        let formatter = DateFormatter()
        formatter.locale = context.locale
        formatter.timeZone = context.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
