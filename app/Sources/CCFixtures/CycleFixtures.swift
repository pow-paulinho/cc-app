import CCBoardView
import CCStudioModel
import Foundation

/// The sheets of a close and a send-back on both ways (CC-62), with fixture data on pow/cc-app:
/// as cycle in CC-14's own worktree, while the core looks for it, ready, running, done and
/// refused, before the board was asked and by the board; and to the board, saying why: no
/// worktree has the branch, and no checkout is chosen. cycle's words are as it prints them
/// (pow/commitcycle packages/cli verify.ts, close.ts, finish-close.ts and start.ts), as the core's
/// fixtures under core/protocol/fixtures/cycle.wait/ carry them. Foundation only, so that the
/// tests on Linux read the same sheets as the pictures.
extension MoveFixtures {
    /// Where cycle runs: the cycle the sessions page names, pow/cc-app's checkout, and CC-14's branch.
    public static let place = CyclePlace(
        cycle: "\(SessionsFixtures.home)/tools/cycle", checkout: "\(SessionsFixtures.home)/code/cc-app", branch: branch)
    /// The worktree that has CC-14's branch checked out.
    public static let worktree = "\(SessionsFixtures.home)/code/cc-app-wt/cc-14"

    /// What `cycle verify --close` prints when the close passed.
    public static let closePassed = """
          3 file(s) changed since 6d5df08c — the fork point with main
          mirrored 12 event(s)
          record .zones/tasks/CC-14.md says Done — commit it with the work

        CC-14 is Done. The record is at .zones/audit/CC-14.md — commit it with the work.

        """

    /// What it prints when it refused before asking the board: the work is merged already.
    public static let closeRefusedHere = (
        stdout: "  0 file(s) changed since 6d5df08c — the fork point with main\n",
        stderr: """

            Not closed.

              manifest — Nothing has changed since the fork point, and this branch is already in main — so the diff is empty because the work is behind you, not because there was none. Closing on this manifest would check nothing.


            """)

    /// What it prints when the board's closing gate refused it.
    public static let closeRefusedByBoard = (
        stdout: "  3 file(s) changed since 6d5df08c — the fork point with main\n  mirrored 12 event(s)\n",
        stderr: """

            Not closed.

              prs — Pull request #41 is still open. Merge it, then close: the closing gate needs a merge GitHub confirmed.


            """)

    /// What `cycle start CC-14 --reason` prints when the task went back.
    public static let sentBack = """

        CC-14 is In Progress on `task/CC-14-the-studio-window`
          back from In Review — the branch still holds the work, and the grant is re-issued
          open   no protected zones — everything unprotected is yours already
          record .zones/tasks/CC-14.md

        """

    /// A close or a send-back on `way`, with what was typed.
    static func onWay(
        _ step: TaskMove.Step, _ way: TaskMove.Way, typed: [TaskMove.Field: String], decider: ProposedWrite.Decider = .pairedMac
    ) -> ProposedWrite {
        var write = move(step, state: "In Review", typed: typed, decider: decider)
        if case .move(var move) = write.kind {
            move.way = way
            write.kind = .move(move)
        }
        return write
    }

    /// The sheets of both ways, in the order the catalog draws them.
    public static let cycle: [State] = {
        let evidence: [TaskMove.Field: String] = [.evidence: "https://github.com/pow/cc-app/pull/41"]
        let reason: [TaskMove.Field: String] = [.reason: "Shift-Tab skips the chips."]
        let found = TaskMove.Way.cycle(place, worktree: worktree)
        let close = onWay(.close, found, typed: evidence)
        let sendBack = onWay(.sendBack, found, typed: reason)
        return [
            State(name: "close-looking", write: onWay(.close, .looking(place), typed: evidence), recorder: nil, state: .ready(note: nil)),
            State(name: "close-cycle", write: close, recorder: nil, state: .ready(note: nil)),
            State(name: "close-cycle-running", write: close, recorder: nil, state: .sending),
            State(name: "close-cycle-done", write: close, recorder: nil, state: .ran(CycleRan(end: .done, stdout: closePassed))),
            State(
                name: "close-cycle-refused", write: close, recorder: nil,
                state: .ran(CycleRan(end: .refused(exit: 1), stdout: closeRefusedHere.stdout, stderr: closeRefusedHere.stderr))),
            State(
                name: "close-cycle-board-refused", write: close, recorder: nil,
                state: .ran(CycleRan(end: .refused(exit: 1), stdout: closeRefusedByBoard.stdout, stderr: closeRefusedByBoard.stderr))),
            State(
                name: "close-board-no-worktree",
                write: onWay(.close, .board(.notFound(.noWorktree, place: place, worktree: nil, names: nil)), typed: evidence, decider: person),
                recorder: "owner@example.com", state: .ready(note: nil)),
            State(name: "send-back-cycle", write: sendBack, recorder: nil, state: .ready(note: nil)),
            State(name: "send-back-cycle-done", write: sendBack, recorder: nil, state: .ran(CycleRan(end: .done, stdout: sentBack))),
            State(
                name: "send-back-board-no-checkout", write: onWay(.sendBack, .board(.noCheckout), typed: reason), recorder: "owner@example.com",
                state: .ready(note: nil)),
        ]
    }()
}
