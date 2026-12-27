import CCBoardView
import CCSessions
import Foundation

/// The confirmation sheet of a session's start (CC-60): the board, the task, the worktree and
/// what it is cut from, and the claude and the cycle that run, then where the start is and how
/// it ended. A gate's refusal is shown in cycle's words as it printed them, and names the
/// worktree, which is kept; a fetch that failed shows git's words, and offers the origin/main
/// the checkout already has, confirmed again. Nothing runs before Touch ID or the Mac's password
/// passes, and nothing is typed into the session. Since CC-65 the start runs claude or codex, and
/// while the app names both the sheet lets the person choose which, before Touch ID.
public enum SessionStartSheetPresenter {
    /// What claude is given to begin with: nothing, so that it waits for the person.
    static let noPrompt = "None: claude starts waiting for you, and CC never types into it"
    /// CC-65: what codex is given to begin with: nothing either, and no setting of the person's.
    static let codexNoPrompt = "None: codex starts waiting for you, and CC never types into it"
    /// CC-65: how codex runs: with its settings on its command line alone, for this session.
    static let codexSettings =
        "Set on codex's command line, for this session alone: notify runs CC's cc-hook, history.persistence is none, and it looks for no update. CC writes nothing to ~/.codex, where Codex keeps its own records, and your own settings apply."
    /// CC-65: what the engine choice is called.
    public static let engineLabel = "Engine"
    /// What becomes of the worktree whatever happens: it stays.
    static let kept = "Kept whatever happens: CC never removes a worktree"
    /// The words of the place a start that started opens.
    public static let openSession = "Open the session"
    /// The button of a start from the origin/main the checkout already has, once a fetch failed.
    public static let fromHeldMain = "Start from the origin/main this checkout already has"

    public static func sheet(_ write: ProposedWrite, state: WriteConfirmationState) -> WriteSheet {
        guard case .session(let session) = write.kind else {
            return WriteSheetPresenter.sheet(write, recorder: nil, state: state)
        }
        let board = write.board
        let task = session.task
        let params = session.params
        let title: String
        let verb: String
        switch params.kind {
        case .start:
            title = "Start a session for \(task)?"
            verb = "Start"
        case .fromHeldMain:
            title = "Start \(task) from the origin/main this checkout already has?"
            verb = fromHeldMain
        case .again:
            title = "Start \(task)'s session again?"
            verb = "Start again"
        }
        let lede =
            "CC runs this on this Mac once, after \(WriteSheetPresenter.confirmation). Nothing runs before, and nothing is typed into the session: you type in its terminal."
        let status = status(session, board: board, state: state)
        let isOver = state.isOver && state != .cancelled
        var sheet = WriteSheet(
            title: title, lede: lede, facts: facts(session, board: board), status: status, confirm: isOver ? nil : verb,
            cancel: isOver ? "Close" : "Cancel", isBusy: state == .authenticating || state == .sending, canCancel: state != .sending,
            voiceOver: status.map { [$0.text, $0.detail].compactMap { $0 }.joined(separator: " ") } ?? "")
        sheet.canConfirm = write.canConfirm
        if case .done(_, let made?) = state, made.session?.status == .started {
            sheet.opens = WriteSheetOpen(text: openSession, voiceOver: "Open \(task)'s session", place: .session(board, task))
        }
        // CC-65: Claude Code or Codex, while the app names both, in that order.
        if session.choosesEngine {
            let ready = state.kind == .ready
            sheet.engines = SessionsView.Engine.allCases.filter { session.engines[$0] != nil }.map { engine in
                let name = SessionsPresenter.engineName(engine)
                let chosen = engine == params.engine
                return WriteSheetEngine(
                    engine: engine, text: name, isSelected: chosen, isEnabled: ready,
                    voiceOver: "Run \(name), with \(session.engines[engine] ?? SessionsPresenter.programName(engine))\(chosen ? ", chosen" : "")")
            }
        }
        return sheet
    }

    /// The board, the task, the worktree and what it is cut from, the checkout, what runs, the
    /// two programs, and that nothing is typed in; for Codex (CC-65), what its command line sets.
    static func facts(_ session: SessionStartWrite, board: BoardName) -> [PageFact] {
        let params = session.params
        let task = session.task
        let program = SessionsPresenter.programName(params.engine)
        var facts = [
            PageFact(label: "Board", value: board.description),
            PageFact(label: "Task", value: session.title.map { "\(task) · \($0)" } ?? task),
        ]
        switch params.kind {
        case .start:
            facts += [
                PageFact(label: "Worktree", value: "\(session.worktree), cut from origin/main once git fetches it"),
                PageFact(label: "Checkout", value: params.checkout),
                PageFact(
                    label: "Runs",
                    value: "git fetch origin main and git worktree add in the checkout; cycle start \(task) in the worktree, where the gate decides; then \(program) there, in a terminal of CC's herdr-core"),
            ]
        case .fromHeldMain:
            let main = session.fetchFailure.map { " (\(short($0.originMain)))" } ?? ""
            facts += [
                PageFact(
                    label: "Worktree", value: "\(session.worktree), cut from the origin/main this checkout already has\(main): git fetches nothing"),
                PageFact(label: "Checkout", value: params.checkout),
                PageFact(
                    label: "Runs",
                    value: "git worktree add in the checkout; cycle start \(task) in the worktree, where the gate decides; then \(program) there, in a terminal of CC's herdr-core"),
            ]
        case .again:
            facts += [
                PageFact(label: "Worktree", value: "\(session.worktree), which CC cut for \(task): nothing is fetched, cut or asked of the gate"),
                PageFact(label: "Runs", value: "\(program) in the worktree, in a terminal of CC's herdr-core"),
            ]
        }
        facts.append(PageFact(label: program, value: params.program))
        if params.kind != .again { facts.append(PageFact(label: "cycle", value: params.cycle)) }
        facts.append(PageFact(label: "Prompt", value: params.engine == .codex ? codexNoPrompt : noPrompt))
        if params.engine == .codex { facts.append(PageFact(label: "Settings", value: codexSettings)) }
        facts.append(PageFact(label: "The worktree", value: kept))
        return facts
    }

    /// A commit's id as git shortens it: its first seven digits.
    static func short(_ commit: String) -> String {
        String(commit.prefix(7))
    }

    /// The words a program printed, as it printed them, the blank lines round them aside: nil
    /// when it printed nothing.
    static func printed(_ text: String?) -> String? {
        guard let text else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
            let last = lines.lastIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
        else { return nil }
        return lines[first...last].joined(separator: "\n")
    }

    /// Where the start is, in a line or two, and how it ended.
    static func status(_ session: SessionStartWrite, board: BoardName, state: WriteConfirmationState) -> WriteSheetStatus? {
        let task = session.task
        switch state {
        case .ready(let note):
            // The fetch failed: nothing was made, and the sheet offers the origin/main held,
            // with git's words, even once Touch ID did not pass for it.
            guard let failure = session.fetchFailure else { return note.map { WriteSheetStatus(tone: .warning, text: $0, detail: nil) } }
            let fetch = "git could not fetch origin's main, so nothing was made. In git's words:"
            return WriteSheetStatus(
                tone: .warning, text: note.map { "\($0) \(fetch)" } ?? fetch, detail: printed(failure.printed) ?? failure.message)
        case .authenticating:
            return WriteSheetStatus(tone: .busy, text: "Waiting for \(WriteSheetPresenter.confirmation)…", detail: nil)
        case .sending:
            let program = SessionsPresenter.programName(session.params.engine)
            let text =
                session.params.kind == .again
                ? "Starting \(program) in \(task)'s worktree…" : "Starting \(task)'s session on this Mac: git, then the gate, then \(program)…"
            return WriteSheetStatus(tone: .busy, text: text, detail: nil)
        case .done(_, let made):
            guard let answer = made?.session else {
                return WriteSheetStatus(tone: .warning, text: "CC's core answered nothing CC can read.", detail: nil)
            }
            return ended(answer)
        case .failed(let message, let sent):
            return sent
                ? WriteSheetStatus(
                    tone: .warning, text: "No answer came back from CC's core: the session may have started. Agent sessions shows it if it did.",
                    detail: message)
                : WriteSheetStatus(tone: .danger, text: "Nothing ran: CC's core could not be asked.", detail: message)
        case .refused(_, let message):
            return WriteSheetStatus(tone: .danger, text: "CC's core refused it, so nothing ran.", detail: message)
        // A start never runs cycle (CC-62's close and send-back do).
        case .cancelled, .signIn, .changed, .made, .ran:
            return nil
        }
    }

    /// How a start ended, as the core answered it: started, or where it stopped, in the words of
    /// the program that stopped it.
    public static func ended(_ answer: SessionStart.Result) -> WriteSheetStatus {
        let task = answer.task
        let message = answer.message ?? ""
        let words = printed(answer.printed)
        let kept = answer.worktree.map { " The worktree is kept at \($0)." } ?? " The worktree is kept."
        switch (answer.status, answer.step) {
        case (.started, _):
            let terminal = answer.terminal.map { " in herdr-core's terminal \($0)" } ?? ""
            let branch = answer.branch.map { ", on \($0)" } ?? ""
            let program = SessionsPresenter.programName(answer.engine ?? .claude)
            return WriteSheetStatus(
                tone: .success, text: "\(task)'s session started.",
                detail: "\(program) runs\(terminal)\(branch). \(SessionPlacePresenter.typing)")
        case (.refused, .gate?):
            return WriteSheetStatus(tone: .danger, text: "The gate did not start \(task).\(kept) In cycle's words:", detail: words ?? message)
        case (.refused, _):
            return WriteSheetStatus(tone: .danger, text: "CC started nothing.", detail: message)
        case (.failed, .fetch?):
            // With the checkout's origin/main at hand, the sheet waits again and offers it.
            let held =
                answer.originMain == nil
                ? "git could not fetch origin's main, and this checkout has no origin/main to start from: nothing was made."
                : "git could not fetch origin's main, so nothing was made."
            return WriteSheetStatus(tone: .danger, text: words == nil ? held : "\(held) In git's words:", detail: words ?? message)
        case (.failed, .worktree?):
            return WriteSheetStatus(tone: .danger, text: "git did not cut the worktree, so nothing ran there.", detail: words ?? message)
        case (.failed, .gate?):
            return WriteSheetStatus(tone: .danger, text: "cycle did not finish.\(kept)", detail: [message, words].compactMap { $0 }.joined(separator: "\n\n"))
        case (.failed, .claude?):
            return WriteSheetStatus(
                tone: .danger, text: "The gate started \(task), but herdr-core did not run claude.\(kept) Start again runs claude there.",
                detail: words ?? message)
        case (.failed, .codex?):
            return WriteSheetStatus(
                tone: .danger, text: "The gate started \(task), but herdr-core did not run codex.\(kept) Start again runs codex there.",
                detail: words ?? message)
        case (.failed, _):
            return WriteSheetStatus(tone: .danger, text: "CC started nothing.", detail: message)
        }
    }
}
