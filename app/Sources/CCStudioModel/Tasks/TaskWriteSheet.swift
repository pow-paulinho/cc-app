import CCBoardView
import Foundation

// The confirmation sheet of a task's write before the gate, and of an access request
// (CC-38): CC-29's sheet, with the facts of the write and the words of how it ended. The
// questions are the console's (pow/commitcycle apps/dashboard/src/components/ScopeForm.vue),
// so a fact reads as the form it came from. CC-74: and the amendment of a started task's ask,
// which goes as the person signed in, and says to sign in while nobody is.

extension WriteSheetPresenter {
    /// The sheet of a task's write in a state. `recorder`: the address of whoever paired this
    /// Mac, when the app has learned it.
    static func taskSheet(_ write: ProposedWrite, recorder: String?, state: WriteConfirmationState) -> WriteSheet {
        guard case .task(let task) = write.kind else { return sheet(write, recorder: recorder, state: state) }
        // CC-74: the amendment of the ask is a person's, with words of its own.
        if case .amend(let name, let fields) = task { return amendSheet(write, title: name, fields: fields, state: state) }
        let board = write.board
        var facts = [PageFact(label: "Board", value: board.description)]
        let title: String
        let confirm: String
        switch task {
        case .create(let name, let requestedBy):
            title = "File a new task?"
            confirm = "File it"
            facts.append(PageFact(label: "Action", value: "File a new task in Triage"))
            facts.append(PageFact(label: "Title", value: name))
            facts.append(
                PageFact(
                    label: "Asked by",
                    value: requestedBy
                        ?? "Unknown. CC does not know the address of whoever paired this Mac, so the board records the task as asked by \u{201C}unknown\u{201D}."
                ))
        case .file(let plan, let item, let itemText, let name):
            title = "File a task on \(plan)#\(item)?"
            confirm = "File it"
            facts.append(PageFact(label: "Action", value: "File a task on a plan's item, in Triage"))
            facts.append(PageFact(label: "Item", value: "\(plan)#\(item): \(itemText)"))
            facts.append(PageFact(label: "Title", value: name ?? "The item's text"))
            facts.append(PageFact(label: "Asked by", value: pairer(recorder, board: board)))
        case .scope(let name, let fields):
            title = "Save the spec of \(fields.task)?"
            confirm = "Save"
            facts.append(PageFact(label: "Action", value: "Change the spec before the gate"))
            facts.append(PageFact(label: "Task", value: "\(fields.task) · \(name)"))
            facts += TaskFormText.facts(of: fields)
        case .todo(let id, let name):
            title = "Move \(id) to Todo?"
            confirm = "Move to Todo"
            facts.append(PageFact(label: "Action", value: "Move to Todo"))
            facts.append(PageFact(label: "Task", value: "\(id) · \(name)"))
            facts.append(PageFact(label: "Move", value: "From Triage to Todo, where the gate can be asked"))
        case .interview(let id, let request):
            title = "Ask for a draft?"
            confirm = "Ask"
            facts.append(PageFact(label: "Action", value: "Ask the board to draft the four answers"))
            if let id { facts.append(PageFact(label: "For", value: id)) }
            facts.append(PageFact(label: "From", value: request))
            facts.append(
                PageFact(
                    label: "Writes",
                    value: "Nothing on the board. The draft comes back to the form, and nothing of it is applied until you choose it."))
        case .amend:
            preconditionFailure("the amendment has its own sheet")
        case .askForAccess(let id, let name, let zone, let zoneName, let mode, let reason, let alternative):
            title = "Ask for \(mode.rawValue) access to \(zoneName ?? zone)?"
            confirm = "Ask"
            facts.append(PageFact(label: "Action", value: "Ask for access"))
            facts.append(PageFact(label: "Task", value: "\(id) · \(name)"))
            facts.append(PageFact(label: "Zone", value: zoneName.map { "\($0) (\(zone))" } ?? zone))
            facts.append(PageFact(label: "Mode", value: mode.rawValue))
            facts.append(PageFact(label: "Reason", value: reason))
            facts.append(PageFact(label: "Otherwise", value: alternative))
            facts.append(PageFact(label: "Asked by", value: pairer(recorder, board: board)))
            facts.append(PageFact(label: "Decided by", value: "The zone's owner, on the board. CC does not decide it."))
        }
        let lede = "CC sends this to \(board) once, after \(confirmation). Nothing is sent before."
        let status = taskStatus(task, board: board, state: state)
        let isOver = [.done, .refused, .failed].contains(state.kind)
        return WriteSheet(
            title: title, lede: lede, facts: facts, status: status, confirm: isOver ? nil : confirm,
            cancel: isOver ? "Close" : "Cancel", isBusy: state == .authenticating || state == .sending,
            canCancel: state != .sending, voiceOver: status.map { [$0.text, $0.detail].compactMap { $0 }.joined(separator: " ") } ?? "")
    }

    /// Who the board records as asking, from the key: whoever paired this Mac.
    static func pairer(_ recorder: String?, board: BoardName) -> String {
        guard let recorder else {
            return "Whoever paired this Mac with \(board): the board records them from this Mac's key. CC does not know their address yet."
        }
        return "\(recorder): who paired this Mac with \(board)"
    }

    static func taskStatus(_ task: TaskWrite, board: BoardName, state: WriteConfirmationState) -> WriteSheetStatus? {
        guard case .done(_, let made) = state else {
            let ended = status(ProposedWrite(board: board, task: task), state: state)
            // The interview writes nothing: no answer from it never means the board did something.
            if case .interview = task, case .failed(let message, _) = state {
                return WriteSheetStatus(tone: .warning, text: "No draft came back.", detail: message)
            }
            return ended
        }
        let shows = "The page shows it after the board's next read."
        switch task {
        case .create:
            let id = made?.task.map { " as \($0)" } ?? ""
            return WriteSheetStatus(
                tone: .success, text: "\(board) filed it\(id). It is in Triage on the board.",
                detail: withOverlaps("It lands unscoped: the four questions come later, at the gate.", made))
        case .file(let plan, let item, _, _):
            let id = made?.task.map { " as \($0)" } ?? ""
            return WriteSheetStatus(
                tone: .success, text: "Filed on \(made?.item ?? "\(plan)#\(item)")\(id). It is in Triage on the board.", detail: shows)
        case .scope(_, let fields):
            return WriteSheetStatus(tone: .success, text: "\(board) saved the spec of \(fields.task).", detail: withOverlaps(shows, made))
        case .todo(let id, _):
            return WriteSheetStatus(tone: .success, text: "\(board) moved \(id) to Todo.", detail: shows)
        case .interview:
            if let refusal = made?.draft?.refusal {
                return WriteSheetStatus(tone: .warning, text: "\(board) would not draft it, in its words:", detail: refusal)
            }
            return WriteSheetStatus(
                tone: .success, text: "\(board) drafted the four answers.", detail: "Nothing is applied until you choose it in the form.")
        case .askForAccess:
            let id = made?.request.map { "\($0) is" } ?? "The request is"
            return WriteSheetStatus(
                tone: .success, text: "\(id) pending on \(board): the zone's owner decides it.", detail: shows)
        case .amend(_, let fields):
            return WriteSheetStatus(tone: .success, text: "\(board) amended the ask of \(fields.task).", detail: shows)
        }
    }

    /// The sheet of an amendment of the ask (CC-74), as the person signed in: what it changes,
    /// with the console's words for its questions, and the name the board records it in; while
    /// nobody who can send it is signed in, that the board takes it only from a person, and how
    /// to sign in, and nothing is sent.
    static func amendSheet(_ write: ProposedWrite, title name: String, fields: BoardWrite.TaskAmend, state: WriteConfirmationState) -> WriteSheet {
        let board = write.board
        let id = fields.task
        let email = write.decider.email
        var facts = [
            PageFact(label: "Board", value: board.description),
            PageFact(label: "Action", value: "Amend the ask after the gate"),
            PageFact(label: "Task", value: "\(id) · \(name)"),
        ]
        facts += TaskFormText.facts(of: fields)
        facts.append(
            PageFact(
                label: "Recorded as",
                value: email.map { "\($0): you, with your own session, beside the text each answer replaces" } ?? signedIn(board)))
        let waits = email == nil
        let lede =
            email.map { "CC sends this to \(board) once, as \($0), after \(confirmation). Nothing is sent before." }
            ?? "Amending the ask is a person's act: \(board) takes it from a person signed in, never from this Mac's key."
        let status: WriteSheetStatus?
        switch state {
        case _ where waits && (state == .signIn || state.kind == .ready):
            status = WriteSheetStatus(
                tone: .warning, text: "Sign in to amend the ask of \(id).",
                detail:
                    "\(board) takes a change to what a started task was started to do only from a person, so CC sends nothing until one of \(board.tenant) is signed in on this Mac: \(AccountPresenter.menuSignIn) in CC's menu."
            )
        case .done(let recordedBy, _):
            let by = (recordedBy ?? email).map { ", recorded as \($0)" } ?? ""
            status = WriteSheetStatus(
                tone: .success, text: "\(board) amended the ask of \(id)\(by).",
                detail: "Its history keeps the text each answer replaced. The page shows it after the board's next read.")
        case .refused(401, let message) where email != nil:
            status = WriteSheetStatus(
                tone: .danger, text: "\(board) no longer takes the session of \(email ?? "") on this Mac: sign in again to do this.", detail: message)
        default:
            status = self.status(write, state: state)
        }
        let isOver = [.done, .refused, .failed].contains(state.kind)
        return WriteSheet(
            title: "Amend the ask of \(id)?", lede: lede, facts: facts, status: status, confirm: isOver || waits ? nil : "Save",
            cancel: isOver || waits ? "Close" : "Cancel", isBusy: state == .authenticating || state == .sending,
            canCancel: state != .sending, voiceOver: status.map { [$0.text, $0.detail].compactMap { $0 }.joined(separator: " ") } ?? "",
            canConfirm: write.canConfirm)
    }
}

// MARK: - The overlaps an answer names (CC-73)

extension WriteSheetPresenter {
    /// A new task's or a scoping's detail, and after it the open tasks the board's answer says
    /// expect or touched the same files, in the words `cycle start` prints them: 'CC-12 · In
    /// Progress · expected app/x.swift · its title'. The detail alone when the answer names none.
    static func withOverlaps(_ detail: String, _ made: WriteMade?) -> String {
        guard let overlaps = made?.overlaps, overlaps.total > 0 else { return detail }
        let count = overlaps.total
        var lines = [
            detail, "",
            "\(count) open \(count == 1 ? "task expects" : "tasks expect") or touched the same files: check with "
                + "\(count == 1 ? "it" : "them") before you start.",
        ]
        lines += overlaps.rows.map { overlap in
            let paths = overlap.paths.rows.joined(separator: ", ") + (overlap.paths.leftOut > 0 ? " and \(overlap.paths.leftOut) more" : "")
            return [overlap.taskId, overlap.state, paths.isEmpty ? nil : "\(overlap.how.rawValue) \(paths)", overlap.title]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if overlaps.leftOut > 0 { lines.append("and \(overlaps.leftOut) more: the task's page lists them.") }
        return lines.joined(separator: "\n")
    }
}
