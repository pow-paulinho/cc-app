import CCBoardView
import Foundation

// The sheet of a close or a send-back (CC-62), or a hand-in (CC-83), that goes as cycle in the
// task's own worktree: while the core looks for the worktree; what runs and where, before it
// runs, behind Touch ID or the Mac's password, and for a hand-in what cycle sends and writes;
// then how cycle ended and what it printed, which the sheet shows as cycle printed it and does
// not judge. A move that goes to the board keeps CC-40's sheet (TaskMoveSheet.swift), with two
// facts more: that it goes to the board, and why; a hand-in, a third: that no files go with it.

extension WriteSheetPresenter {
    /// What the sheet says cycle printed above.
    public static let printedLabel = "What cycle printed"

    /// The sheet of a close, a send-back or a hand-in while the core looks for the task's
    /// worktree, or once it found it; nil on the board's way, and for any other move.
    static func cycleSheet(_ write: ProposedWrite, move: TaskMove, recorder: String?, state: WriteConfirmationState) -> WriteSheet? {
        switch move.way {
        case .looking(let place)?: lookingSheet(write, move: move, place: place, state: state)
        case .cycle(let place, let worktree)?: runSheet(write, move: move, place: place, worktree: worktree, state: state)
        case .board?, nil: nil
        }
    }

    /// While the core looks: the move, and where it looks. Nothing can be confirmed yet.
    static func lookingSheet(_ write: ProposedWrite, move: TaskMove, place: CyclePlace, state: WriteConfirmationState) -> WriteSheet {
        var facts = [PageFact(label: "Board", value: write.board.description)]
        facts.append(PageFact(label: "Task", value: move.title.map { "\(move.task) · \($0)" } ?? move.task))
        facts += moveFacts(move)
        facts.append(PageFact(label: "Way", value: "Looking for the task's own worktree on this Mac, to run cycle there"))
        let status: WriteSheetStatus? =
            state.kind == .ready
            ? WriteSheetStatus(tone: .busy, text: "Looking for the worktree of \(place.checkout) that has \(place.branch) checked out…", detail: nil)
            : nil
        return WriteSheet(
            title: title(move),
            lede: "CC looks for the worktree that has \(place.branch) checked out, to run \(move.cycleCommand) there. Nothing runs before \(confirmation).",
            facts: facts, status: status, confirm: state.isOver ? nil : confirmText(move.step), cancel: state.isOver ? "Close" : "Cancel",
            isBusy: true, canCancel: true, voiceOver: status?.text ?? "",
            fields: move.fields.map { field(for: $0, of: move, isEnabled: false) }, canConfirm: false)
    }

    /// The worktree found: what runs and where, before it runs; then how cycle ended, and its words.
    static func runSheet(
        _ write: ProposedWrite, move: TaskMove, place: CyclePlace, worktree: String, state: WriteConfirmationState
    ) -> WriteSheet {
        let isOver = state.isOver && state != .cancelled
        var facts = [PageFact(label: "Board", value: write.board.description)]
        facts.append(PageFact(label: "Task", value: move.title.map { "\(move.task) · \($0)" } ?? move.task))
        facts += moveFacts(move)
        facts.append(PageFact(label: "Way", value: "cycle, in the task's own worktree on this Mac"))
        let runs = commandLine(move)
        // A hand-in's note is the field below, whole: VoiceOver hears that it is one argument (CC-83).
        let heard = move.step == .handIn ? "\(move.cycleCommand), with the note below as its one argument" : runs
        facts.append(PageFact(label: "Runs", value: runs, voiceOver: "Runs: \(heard), in \(worktree)"))
        if move.step == .handIn { facts += handInFacts(write.board) }
        facts.append(PageFact(label: "Worktree", value: worktree))
        facts.append(PageFact(label: "Branch", value: place.branch))
        facts.append(PageFact(label: "cycle", value: place.cycle))
        facts.append(PageFact(label: "Recorded as", value: "Whoever cycle is signed in as on this Mac: cycle's own login, not CC's sign-in"))

        let lede = "This runs \(move.cycleCommand) in \(worktree), once, after \(confirmation). Nothing runs before."
        let status = runStatus(write, move: move, worktree: worktree, state: state)
        var printed: WriteSheetPrinted?
        if case .ran(let ran) = state, !ran.printed.isEmpty {
            printed = WriteSheetPrinted(
                label: printedLabel, text: ran.printed, note: ran.cut ? "cycle printed more than CC shows: the rest is left out." : nil,
                voiceOver: "\(printedLabel): \(ran.printed)")
        }
        // VoiceOver hears what runs and where while the sheet waits, then where it is, and cycle's words.
        let said = status.map { [$0.text, $0.detail].compactMap { $0 }.joined(separator: " ") } ?? (state.kind == .ready ? lede : "")
        return WriteSheet(
            title: title(move), lede: lede, facts: facts, status: status, confirm: isOver ? nil : confirmText(move.step),
            cancel: isOver ? "Close" : "Cancel", isBusy: state == .authenticating || state == .sending, canCancel: state != .sending,
            voiceOver: [said, printed?.voiceOver ?? ""].filter { !$0.isEmpty }.joined(separator: " "),
            fields: move.fields.map { cycleField(for: $0, of: move, isEnabled: state.kind == .ready) }, canConfirm: write.canConfirm,
            printed: printed)
    }

    /// The command as the sheet shows it: cycle, then each argument as the core passes it, one
    /// with a space or a quote in double quotes. Only words: the core passes each argument
    /// whole, and no shell reads them. A hand-in's note is named, not repeated: it is the field
    /// below, whole, lines and all (CC-83).
    static func commandLine(_ move: TaskMove) -> String {
        if move.step == .handIn { return "\(move.cycleCommand) <the note below>" }
        return (["cycle"] + move.cycleArguments.map(shown)).joined(separator: " ")
    }

    /// What a hand-in run as cycle sends, and what cycle writes in the worktree (CC-83): what
    /// `cycle submit` does from the person's terminal, and no more.
    static func handInFacts(_ board: BoardName) -> [PageFact] {
        [
            PageFact(
                label: "Sends",
                value: "To \(board): the note, the files the branch changed since main, and the task's events, as cycle submit sends them from your terminal."),
            PageFact(
                label: "Writes",
                value: "In the worktree, what cycle submit writes from your terminal: the task's record moved to In Review, unless the board keeps the records, and committed on its branch, with AGENTS.md's CC block when cycle settles it; the grant's file removed; CLAUDE.local.md cleared. It pushes nothing and opens no pull request."),
        ]
    }

    static func shown(_ argument: String) -> String {
        let plain = !argument.isEmpty && argument.unicodeScalars.allSatisfy { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar) && !"\"'\\$`;&|<>()*?!#~".unicodeScalars.contains(scalar)
        }
        if plain { return argument }
        return "\"" + argument.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// A field of the sheet on the cycle way: CC-40's, saying which of cycle's arguments it is.
    static func cycleField(for key: TaskMove.Field, of move: TaskMove, isEnabled: Bool) -> WriteSheetField {
        let field = field(for: key, of: move, isEnabled: isEnabled)
        let label: String
        let hint: String
        switch key {
        case .evidence:
            label = field.label
            hint =
                move.context.qualityGate.map { "The quality gate is \"\($0)\": give a link to its evidence. Each link goes to cycle as its own --evidence." }
                ?? "One link a line, if there is any. Each goes to cycle as its own --evidence."
        case .override:
            label = "Override (optional)"
            hint =
                "Only if cycle refused for files that avoided the hook: at least four words. It goes to cycle once, as --override, and the record keeps it as an override, never as a pass."
        case .reason:
            label = field.label
            hint = "One line. It goes to cycle as --reason, and is recorded with the send-back and the new grant."
        case .note:
            label = field.label
            hint =
                "The final report, under \"## Done\", \"## Verification\" and \"## Criteria\". It goes to cycle whole, as --note, and the board keeps it on the ticket. Control-Tab leaves the field."
        case .branch, .checkout:
            return field
        }
        return WriteSheetField(
            key: key, label: label, text: field.text, placeholder: field.placeholder, hint: field.isWrong ? field.hint : hint,
            isWrong: field.isWrong, isMultiline: field.isMultiline, isRequired: field.isRequired, isEnabled: field.isEnabled,
            voiceOver: field.isRequired ? "\(label), required" : label)
    }

    /// Where a run as cycle is: Touch ID, cycle running, and how it ended.
    static func runStatus(_ write: ProposedWrite, move: TaskMove, worktree: String, state: WriteConfirmationState) -> WriteSheetStatus? {
        let command = move.cycleCommand
        switch state {
        case .sending:
            // A close checks the work first, and can run the task's checks; a hand-in reads the
            // branch's files; a send-back only asks.
            let detail =
                switch move.step {
                case .close: "cycle checks the work, then asks \(write.board). It can take a few minutes: the sheet waits until it ends."
                case .handIn: "cycle reads the files the branch changed, then asks \(write.board) to take the hand-in. The sheet waits until it ends."
                default: "cycle asks \(write.board) to send it back. The sheet waits until it ends."
                }
            return WriteSheetStatus(tone: .busy, text: "Running \(command) in \(worktree)…", detail: detail)
        case .ran(let ran):
            let next = "The page shows it after the board's next read."
            switch ran.end {
            case .done:
                return WriteSheetStatus(tone: .success, text: "\(command) ended done.", detail: next)
            case .refused(let exit):
                return WriteSheetStatus(
                    tone: .danger, text: "\(command) refused, with exit \(exit).",
                    detail: ran.printed.isEmpty ? "cycle printed nothing to say why." : "What cycle printed says why.")
            case .failed(let message, let ran):
                return ran
                    ? WriteSheetStatus(tone: .warning, text: "cycle did not end on its own: it may have done it.", detail: "\(message) \(next)")
                    : WriteSheetStatus(tone: .danger, text: "cycle was not run, so nothing was done.", detail: message)
            }
        default:
            return status(write, state: state)
        }
    }

    // MARK: The board's way

    /// A close, a send-back or a hand-in that goes to the board (CC-62, CC-83): that it does,
    /// and why, and for a hand-in that the note goes alone; none for a move with no way, as every
    /// move went since CC-40.
    static func boardWayFacts(_ move: TaskMove, board: BoardName) -> [PageFact] {
        guard case .board(let why)? = move.way else { return [] }
        var facts = [
            PageFact(label: "Way", value: "Sent to \(board) by CC, not run with cycle"),
            PageFact(label: "Why", value: whyWords(why, move: move, board: board)),
        ]
        if move.step == .handIn { facts.append(PageFact(label: "Files", value: handInAlone)) }
        return facts
    }

    /// What a hand-in sent to the board carries, and what it does not (CC-83).
    static let handInAlone = "None: the note goes alone. Handed in with cycle in the task's own worktree, the files the branch changed would go with it."

    /// What VoiceOver hears of a move that goes to the board while its sheet says nothing else:
    /// that it does, and why, and for a hand-in that the note goes alone.
    static func boardWayVoiceOver(_ move: TaskMove, board: BoardName) -> String {
        guard case .board(let why)? = move.way else { return "" }
        let said = "This goes to \(board), not to cycle: \(whyWords(why, move: move, board: board))"
        return move.step == .handIn ? "\(said) No files go with the note." : said
    }

    /// Why a close, a send-back or a hand-in goes to the board, in a sentence or two.
    public static func whyWords(_ why: BoardWhy, move: TaskMove, board: BoardName) -> String {
        switch why {
        case .noCheckout:
            return "No checkout of \(board) is chosen on this Mac. Choose one on its Agent sessions page to hand in, close and send back with cycle."
        case .noCycle:
            return "CC names no cycle on this Mac: none is in the usual install places, and none is chosen on the Agent sessions page."
        case .noBranch:
            return "\(move.task)'s page names no branch of its own, so CC cannot tell which worktree is the task's."
        case .notFound(let miss, let place, let worktree, let names):
            let listed = worktree ?? "A worktree"
            switch miss {
            case .noWorktree:
                return "No worktree of \(place.checkout) has \(place.branch) checked out."
            case .several:
                return "More than one worktree of \(place.checkout) has \(place.branch) checked out, so which is the task's own is not CC's to say."
            case .gone:
                return "git lists \(listed) with \(place.branch) checked out, but its folder is not there."
            case .noBoard:
                return "\(listed) has \(place.branch) checked out, but its .zones/board.json names no board CC reads."
            case .otherBoard:
                return "\(listed) has \(place.branch) checked out, but its .zones/board.json names \(names ?? "another board"), not \(board)."
            case .notACheckout:
                return "\(place.checkout), the checkout chosen for \(board), is not there, or git finds no repository in it."
            }
        case .unlooked(let place, let message):
            return "CC could not look for the task's worktree in \(place.checkout): \(message)"
        }
    }
}
