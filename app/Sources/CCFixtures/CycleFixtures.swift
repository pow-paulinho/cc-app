import CCBoardView
import CCStudioModel
import Foundation

/// The sheets of a close and a send-back on both ways (CC-62), and of a hand-in (CC-83), with
/// fixture data on pow/cc-app: as cycle in CC-14's own worktree, while the core looks for it,
/// ready, running, done and refused, before the board was asked and by the board; and to the
/// board, saying why: no worktree has the branch, and no checkout is chosen. cycle's words are as
/// it prints them (pow/commitcycle packages/cli verify.ts, close.ts, finish-close.ts, start.ts,
/// submit.ts and capture.ts), as the core's fixtures under core/protocol/fixtures/cycle.wait/
/// carry them. Foundation only, so that the tests on Linux read the same sheets as the pictures.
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

    /// What `cycle submit --note` prints when the board took the hand-in (CC-83): CC-14's quality
    /// gate is standard, so it says how the close will ask for evidence.
    public static let handedIn = """
          mirrored 12 event(s)
          CC-14 is now In Review
          note   on the ticket
          .zones/tasks/CC-14.md — In Review
          the grant is gone — protected zones are closed again
          CLAUDE.local.md cleared — no task is active
          and committed — the hand-in carries its own record

          The quality gate on CC-14 is "standard", so `cycle verify --close` will ask for evidence
          and refuse without it. Attach it with --evidence, which takes a URL or a path and repeats:

              cycle verify --close --evidence https://…
              cycle verify --close --evidence <a path you have committed>

          A path has to be committed in this repository first — the repo is the source of truth, not
          object storage, and a capture the record cannot resolve is evidence of nothing.

          The grant went back with this hand-in, so the capture cannot be written from here any more.
          If it is not committed yet: `cycle start CC-14 --reason "<why it is coming back>"` returns
          the task to In Progress and re-issues the grant. The close is unchanged and waits where it is.

        Handed in. Open the PR when you are ready.

        Nothing closes it for you: when the work lands, run `cycle verify --close` to check the
        diff against what the task declared and write its audit record. Until then the task sits
        in In Review and leaves no trail.


        """

    /// What it prints when the board refused it: CC-14 is In Review already, with a report.
    public static let handInRefused = (
        stdout:
            "  note: the board answering this call sees CC-14 in \"In Review\" (updated 2026-12-12T08:40:00.000Z) — if that is not the state you see elsewhere, you are looking at two different stores\n",
        stderr: """

            Not submitted.

              state — A task in "In Review" can only move to Done or In Progress — not In Review.


            """)

    /// A close, a send-back or a hand-in on `way`, with what was typed: a hand-in of CC-14 In
    /// Progress, the others In Review.
    static func onWay(
        _ step: TaskMove.Step, _ way: TaskMove.Way, typed: [TaskMove.Field: String], decider: ProposedWrite.Decider = .pairedMac
    ) -> ProposedWrite {
        var write = move(step, state: step == .handIn ? "In Progress" : "In Review", typed: typed, decider: decider)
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
        let handIn = onWay(.handIn, found, typed: [.note: note])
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
            // CC-83: a hand-in as cycle, with the files the branch changed, and to the board, with the note alone.
            State(name: "hand-in-cycle", write: handIn, recorder: nil, state: .ready(note: nil)),
            State(name: "hand-in-cycle-running", write: handIn, recorder: nil, state: .sending),
            State(name: "hand-in-cycle-done", write: handIn, recorder: nil, state: .ran(CycleRan(end: .done, stdout: handedIn))),
            State(
                name: "hand-in-cycle-refused", write: handIn, recorder: nil,
                state: .ran(CycleRan(end: .refused(exit: 1), stdout: handInRefused.stdout, stderr: handInRefused.stderr))),
            State(
                name: "hand-in-board-no-worktree",
                write: onWay(.handIn, .board(.notFound(.noWorktree, place: place, worktree: nil, names: nil)), typed: [.note: note]),
                recorder: "owner@example.com", state: .ready(note: nil)),
        ]
    }()
}
