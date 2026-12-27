import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// Hand in, close and send back in the task's own worktree (CC-62, CC-83): which way a close, a
/// send-back or a hand-in goes, as cycle where this Mac can and to the board otherwise; what the
/// sheet and VoiceOver say runs and where, or why it goes to the board; what Touch ID confirms,
/// and what the core is asked to run, once; and how cycle's end is shown, in its own words.
@Suite @MainActor struct CycleWayTests {
    let board = StudioFixtures.ccApp
    let place = MoveFixtures.place
    let worktree = MoveFixtures.worktree
    typealias Authenticator = WriteConfirmationTests.Authenticator
    typealias Sender = WriteConfirmationTests.Sender

    /// A close or a send-back of CC-14, In Review, or a hand-in, In Progress (CC-83), on its
    /// branch, with what was typed.
    func move(_ step: TaskMove.Step, typed: [TaskMove.Field: String] = [:], branch: String? = MoveFixtures.place.branch) -> TaskMove {
        let state = step == .handIn ? "In Progress" : "In Review"
        var move = TaskMove(step: step, task: "CC-14", title: "The Studio window", state: state, context: TaskMove.Context(branch: branch))
        for (field, text) in typed { move.set(field, text) }
        return move
    }

    func onWay(_ move: TaskMove, _ way: TaskMove.Way?, decider: ProposedWrite.Decider = .pairedMac) -> ProposedWrite {
        var move = move
        move.way = way
        return ProposedWrite(board: board, move: move, decider: decider)
    }

    /// The Mac as the sessions page found it: pow/cc-app's checkout chosen, and cycle chosen.
    let mac = SessionsFixtures.mac

    /// The core's stand-in for the look: it answers `answer`, and records each place it was asked.
    final class Finder: WorktreeFinding, @unchecked Sendable {
        private let lock = NSLock()
        private var places: [CyclePlace] = []
        let answer: @Sendable (CyclePlace) -> WorktreeFind.Result

        init(_ answer: @escaping @Sendable (CyclePlace) -> WorktreeFind.Result) {
            self.answer = answer
        }

        var asked: [CyclePlace] { lock.withLock { places } }

        func find(board: BoardName, place: CyclePlace) async -> WorktreeFind.Result {
            lock.withLock { places.append(place) }
            return answer(place)
        }
    }

    static func found(_ worktree: String) -> @Sendable (CyclePlace) -> WorktreeFind.Result {
        { place in
            WorktreeFind.Result(board: "pow/cc-app", checkout: place.checkout, branch: place.branch, status: .found, worktree: worktree)
        }
    }

    // MARK: Which way

    @Test func aCloseASendBackOrAHandInLooksForItsWorktreeWhenTheMacHasACheckoutACycleAndTheTaskABranch() {
        for step in [TaskMove.Step.close, .sendBack, .handIn] {
            #expect(TaskMove.way(for: move(step), board: board, mac: mac) == .looking(place))
        }
        #expect(place.cycle == "/Users/someone/tools/cycle" && place.checkout == "/Users/someone/code/cc-app")
    }

    @Test func otherwiseItGoesToTheBoardAndSaysWhy() {
        #expect(TaskMove.way(for: move(.close), board: board, mac: MacSetup()) == .board(.noCheckout))
        var noCycle = mac
        noCycle.programs[.cycle] = .notFound(searched: ["/usr/local/bin"])
        #expect(TaskMove.way(for: move(.close), board: board, mac: noCycle) == .board(.noCycle))
        noCycle.programs[.cycle] = nil
        #expect(TaskMove.way(for: move(.sendBack), board: board, mac: noCycle) == .board(.noCycle))
        // A checkout of another board is not this one's.
        #expect(TaskMove.way(for: move(.close), board: StudioFixtures.commitcycle, mac: mac) == .board(.noCheckout))
        // A branch that binds no task, or another, is not the task's.
        for branch in [nil, "main", "task/CC-140-other", "task/CC-14 with a space", "feature/CC-14-x"] {
            #expect(TaskMove.way(for: move(.close, branch: branch), board: board, mac: mac) == .board(.noBranch), "\(branch ?? "nil")")
        }
        for branch in ["task/CC-14", "task/CC-14-the-studio-window", "spike/CC-14/try", "fix/CC-14-x", "feat/CC-14-y"] {
            #expect(TaskMove.way(for: move(.close, branch: branch), board: board, mac: mac) != .board(.noBranch), "\(branch)")
        }
    }

    @Test func noOtherMoveHasAWay() {
        for step in [TaskMove.Step.start, .pause, .cancel, .renew, .check(criterion: 1, checked: true)] {
            #expect(TaskMove.way(for: move(step), board: board, mac: mac) == nil)
        }
    }

    @Test func theCoresAnswerSettlesTheWay() {
        func answer(_ status: WorktreeFind.Status, reason: WorktreeFind.Miss? = nil, worktree: String? = nil, names: String? = nil, message: String? = nil)
            -> WorktreeFind.Result
        {
            WorktreeFind.Result(
                board: "pow/cc-app", checkout: place.checkout, branch: place.branch, status: status, worktree: worktree, reason: reason, names: names,
                message: message)
        }
        #expect(TaskMove.Way.found(answer(.found, worktree: worktree), in: place) == .cycle(place, worktree: worktree))
        for miss in WorktreeFind.Miss.allCases {
            #expect(TaskMove.Way.found(answer(.notFound, reason: miss), in: place) == .board(.notFound(miss, place: place, worktree: nil, names: nil)))
        }
        #expect(
            TaskMove.Way.found(answer(.notFound, reason: .otherBoard, worktree: worktree, names: "pow/commitcycle"), in: place)
                == .board(.notFound(.otherBoard, place: place, worktree: worktree, names: "pow/commitcycle")))
        #expect(TaskMove.Way.found(answer(.failed, message: "git did not list the worktrees within 5 s."), in: place)
            == .board(.unlooked(place: place, message: "git did not list the worktrees within 5 s.")))
        // An answer for another branch is not this move's.
        var other = answer(.found, worktree: worktree)
        other.branch = "task/CC-15-x"
        guard case .board(.unlooked) = TaskMove.Way.found(other, in: place) else {
            Issue.record("an answer for another branch settled the way")
            return
        }
    }

    // MARK: What runs

    @Test func aCloseRunsWithEachLinkAndTheOverrideTrimmedAndASendBackWithItsReason() throws {
        let close = onWay(
            move(.close, typed: [.evidence: " https://github.com/pow/cc-app/pull/41\nhttps://github.com/pow/cc-app/commit/6d5df08 ", .override: "  The formatter moved two files.  "]),
            .cycle(place, worktree: worktree))
        let run = try #require(close.cycleRun)
        #expect(run == CycleRun.Params(
            board: "pow/cc-app", cycle: place.cycle, checkout: place.checkout, branch: place.branch, worktree: worktree, action: .close,
            fields: .close(
                task: "CC-14", evidence: ["https://github.com/pow/cc-app/pull/41", "https://github.com/pow/cc-app/commit/6d5df08"],
                override: "The formatter moved two files.")))
        guard case .move(let closing) = close.kind else { return }
        #expect(closing.cycleArguments == [
            "verify", "--close", "--evidence", "https://github.com/pow/cc-app/pull/41", "--evidence", "https://github.com/pow/cc-app/commit/6d5df08",
            "--override", "The formatter moved two files.",
        ])
        // No override typed, none passed.
        #expect(onWay(move(.close), .cycle(place, worktree: worktree)).cycleRun?.fields == .close(task: "CC-14", evidence: [], override: nil))

        let sendBack = onWay(move(.sendBack, typed: [.reason: " Shift-Tab skips the chips. "]), .cycle(place, worktree: worktree))
        #expect(sendBack.cycleRun?.action == .sendBack)
        #expect(sendBack.cycleRun?.fields == .sendBack(task: "CC-14", reason: "Shift-Tab skips the chips."))
        guard case .move(let sending) = sendBack.kind else { return }
        #expect(sending.cycleArguments == ["start", "CC-14", "--reason", "Shift-Tab skips the chips."])
    }

    @Test func nothingRunsAsCycleOnAnyOtherWay() {
        for way: TaskMove.Way? in [nil, .looking(place), .board(.noCheckout)] {
            #expect(onWay(move(.close), way).cycleRun == nil)
        }
        #expect(WriteFixtures.approve.cycleRun == nil)
    }

    @Test func touchIDIsAskedWithTheCommandAndWhereNotAsThePersonSignedInToCC() {
        let close = onWay(move(.close), .cycle(place, worktree: worktree), decider: MoveFixtures.person)
        #expect(close.authenticationReason == "close CC-14 of pow/cc-app by running cycle verify --close in \(worktree)")
        let sendBack = onWay(move(.sendBack, typed: [.reason: "Again."]), .cycle(place, worktree: worktree))
        #expect(sendBack.authenticationReason == "send back CC-14 of pow/cc-app by running cycle start CC-14 --reason in \(worktree)")
        // To the board, as CC-40 asks.
        #expect(onWay(move(.close), .board(.noCheckout), decider: MoveFixtures.person).authenticationReason == "close CC-14 on pow/cc-app as owner@example.com")
    }

    @Test func nothingCanBeConfirmedWhileTheCoreLooksAndRunAsCycleACloseWaitsForNobodyToSignIn() {
        let typed: [TaskMove.Field: String] = [.evidence: "https://github.com/pow/cc-app/pull/41"]
        #expect(!onWay(move(.close, typed: typed), .looking(place), decider: MoveFixtures.person).canConfirm)
        #expect(onWay(move(.close, typed: typed), .cycle(place, worktree: worktree)).canConfirm)
        // To the board, a reviewer's close still goes only as a person signed in (CC-40).
        #expect(!onWay(move(.close, typed: typed), .board(.noCheckout)).canConfirm)
        #expect(onWay(move(.close, typed: typed), .board(.noCheckout), decider: MoveFixtures.person).canConfirm)
        // An override that says too little is still wrong.
        #expect(!onWay(move(.close, typed: [.override: "Too short."]), .cycle(place, worktree: worktree)).canConfirm)
        // A send-back still needs its reason.
        #expect(!onWay(move(.sendBack), .cycle(place, worktree: worktree)).canConfirm)
    }

    // MARK: The sheet's words

    @Test func theSheetSaysWhatRunsAndWhereBeforeItRuns() throws {
        let sheet = try #require(MoveFixtures.state(named: "close-cycle")).screen
        #expect(sheet.title == "Close CC-14?")
        #expect(sheet.lede == "This runs cycle verify --close in \(worktree), once, after Touch ID or your Mac's password. Nothing runs before.")
        #expect(sheet.facts.map(\.label) == ["Board", "Task", "Move", "Criteria", "Closing gate", "Way", "Runs", "Worktree", "Branch", "cycle", "Recorded as"])
        let facts = Dictionary(uniqueKeysWithValues: sheet.facts.map { ($0.label, $0) })
        #expect(facts["Way"]?.value == "cycle, in the task's own worktree on this Mac")
        #expect(facts["Runs"]?.value == "cycle verify --close --evidence https://github.com/pow/cc-app/pull/41")
        #expect(facts["Runs"]?.voiceOver == "Runs: cycle verify --close --evidence https://github.com/pow/cc-app/pull/41, in \(worktree)")
        #expect(facts["Worktree"]?.value == worktree)
        #expect(facts["Branch"]?.value == "task/CC-14-the-studio-window")
        #expect(facts["cycle"]?.value == "/Users/someone/tools/cycle")
        #expect(facts["Recorded as"]?.value == "Whoever cycle is signed in as on this Mac: cycle's own login, not CC's sign-in")
        // VoiceOver hears what runs and where.
        #expect(sheet.voiceOver == sheet.lede)
        #expect(sheet.confirm == "Close the task" && sheet.canConfirm && !sheet.isBusy)
        // The override goes to cycle once, when given.
        #expect(sheet.fields.map(\.key) == [.evidence, .override])
        let override = try #require(sheet.fields.last)
        #expect(override.label == "Override (optional)" && !override.isRequired && override.voiceOver == "Override (optional)")
        #expect(override.hint.contains("--override"))
        #expect(try #require(sheet.fields.first).hint.contains("--evidence"))
    }

    @Test func aSendBacksSheetSaysItsCommandWithTheReasonAsTyped() throws {
        let sheet = try #require(MoveFixtures.state(named: "send-back-cycle")).screen
        #expect(sheet.lede == "This runs cycle start CC-14 --reason in \(worktree), once, after Touch ID or your Mac's password. Nothing runs before.")
        #expect(sheet.facts.first { $0.label == "Runs" }?.value == #"cycle start CC-14 --reason "Shift-Tab skips the chips.""#)
        #expect(sheet.fields.map(\.key) == [.reason])
        #expect(try #require(sheet.fields.first).hint.contains("--reason"))
    }

    @Test func aValueTheShellWouldReadIsShownQuotedAndPassedAsTyped() throws {
        let typed = #"--from-history "$(touch x)"; rm -rf ~"#
        let write = onWay(move(.sendBack, typed: [.reason: typed]), .cycle(place, worktree: worktree))
        let sheet = WriteSheetPresenter.sheet(write, recorder: nil, state: .ready(note: nil))
        #expect(sheet.facts.first { $0.label == "Runs" }?.value == #"cycle start CC-14 --reason "--from-history \"$(touch x)\"; rm -rf ~""#)
        #expect(write.cycleRun?.fields.reason == typed)
    }

    @Test func whileTheCoreLooksTheSheetSaysWhereAndNothingCanBeConfirmed() throws {
        let sheet = try #require(MoveFixtures.state(named: "close-looking")).screen
        #expect(sheet.isBusy && !sheet.canConfirm)
        #expect(sheet.status == WriteSheetStatus(
            tone: .busy, text: "Looking for the worktree of /Users/someone/code/cc-app that has task/CC-14-the-studio-window checked out…", detail: nil))
        #expect(sheet.voiceOver == sheet.status?.text)
        #expect(sheet.lede.contains("Nothing runs before Touch ID or your Mac's password."))
        #expect(sheet.fields.allSatisfy { !$0.isEnabled })
    }

    @Test func runningTheSheetWaitsAndCannotBeCancelled() throws {
        let sheet = try #require(MoveFixtures.state(named: "close-cycle-running")).screen
        #expect(sheet.isBusy && !sheet.canCancel)
        #expect(sheet.status == WriteSheetStatus(
            tone: .busy, text: "Running cycle verify --close in \(worktree)…",
            detail: "cycle checks the work, then asks pow/cc-app. It can take a few minutes: the sheet waits until it ends."))
        #expect(sheet.voiceOver.hasPrefix("Running cycle verify --close in \(worktree)…"))
        // A send-back only asks the board.
        let sendBack = onWay(move(.sendBack, typed: [.reason: "Again."]), .cycle(place, worktree: worktree))
        let sending = WriteSheetPresenter.sheet(sendBack, recorder: nil, state: .sending)
        #expect(sending.status == WriteSheetStatus(
            tone: .busy, text: "Running cycle start CC-14 --reason in \(worktree)…",
            detail: "cycle asks pow/cc-app to send it back. The sheet waits until it ends."))
        #expect(sending.isBusy && !sending.canCancel)
    }

    @Test func cyclesEndIsShownInItsOwnWordsWithHowItEnded() throws {
        let done = try #require(MoveFixtures.state(named: "close-cycle-done")).screen
        #expect(done.status == WriteSheetStatus(tone: .success, text: "cycle verify --close ended done.", detail: "The page shows it after the board's next read."))
        let printed = try #require(done.printed)
        #expect(printed.label == "What cycle printed")
        #expect(printed.text == """
              3 file(s) changed since 6d5df08c — the fork point with main
              mirrored 12 event(s)
              record .zones/tasks/CC-14.md says Done — commit it with the work

            CC-14 is Done. The record is at .zones/audit/CC-14.md — commit it with the work.
            """)
        #expect(printed.note == nil)
        #expect(done.voiceOver == "cycle verify --close ended done. The page shows it after the board's next read. What cycle printed: \(printed.text)")
        #expect(done.confirm == nil && done.cancel == "Close")

        for name in ["close-cycle-refused", "close-cycle-board-refused"] {
            let refused = try #require(MoveFixtures.state(named: name)).screen
            #expect(refused.status == WriteSheetStatus(tone: .danger, text: "cycle verify --close refused, with exit 1.", detail: "What cycle printed says why."), "\(name)")
            #expect(refused.printed?.text.contains("Not closed.") == true, "\(name)")
            #expect(refused.voiceOver.contains("Not closed."), "\(name)")
        }
        // cycle's words, whole: the refusal before the board was asked, and the board's.
        let here = try #require(MoveFixtures.state(named: "close-cycle-refused")).screen
        #expect(here.printed?.text.contains("manifest — Nothing has changed since the fork point") == true)
        let board = try #require(MoveFixtures.state(named: "close-cycle-board-refused")).screen
        #expect(board.printed?.text.contains("prs — Pull request #41 is still open.") == true)

        let sentBack = try #require(MoveFixtures.state(named: "send-back-cycle-done")).screen
        #expect(sentBack.status?.text == "cycle start CC-14 --reason ended done.")
        #expect(sentBack.printed?.text.hasPrefix("CC-14 is In Progress on `task/CC-14-the-studio-window`") == true)
    }

    @Test func aRunThatDidNotEndOnItsOwnMayHaveDoneItAndOneNotRunDidNothing() {
        let close = onWay(move(.close), .cycle(place, worktree: worktree))
        let stopped = WriteSheetPresenter.sheet(
            close, recorder: nil,
            state: .ran(CycleRan(end: .failed(message: "cycle did not end within 10 minutes, so the core stopped it. It may have done it first.", ran: true), stdout: "  3 file(s)\n", cut: true)))
        #expect(stopped.status?.tone == .warning)
        #expect(stopped.status?.text == "cycle did not end on its own: it may have done it.")
        #expect(stopped.printed?.note == "cycle printed more than CC shows: the rest is left out.")
        let notRun = WriteSheetPresenter.sheet(close, recorder: nil, state: .ran(CycleRan(end: .failed(message: "cycle could not be started: ENOENT.", ran: false))))
        #expect(notRun.status == WriteSheetStatus(tone: .danger, text: "cycle was not run, so nothing was done.", detail: "cycle could not be started: ENOENT."))
        #expect(notRun.printed == nil)
        // A refusal that printed nothing says so.
        let silent = WriteSheetPresenter.sheet(close, recorder: nil, state: .ran(CycleRan(end: .refused(exit: 2))))
        #expect(silent.status?.detail == "cycle printed nothing to say why.")
        #expect(CycleRan(end: .done).mayHaveHappened && !CycleRan(end: .refused(exit: 1)).mayHaveHappened)
        #expect(CycleRan(end: .failed(message: "", ran: true)).mayHaveHappened && !CycleRan(end: .failed(message: "", ran: false)).mayHaveHappened)
    }

    @Test func toTheBoardTheSheetSaysWhyAndVoiceOverHearsIt() throws {
        let sheet = try #require(MoveFixtures.state(named: "close-board-no-worktree")).screen
        #expect(sheet.lede == "CC sends this to pow/cc-app once, as owner@example.com, after Touch ID or your Mac's password. Nothing is sent before.")
        let facts = Dictionary(uniqueKeysWithValues: sheet.facts.map { ($0.label, $0.value) })
        #expect(facts["Way"] == "Sent to pow/cc-app by CC, not run with cycle")
        #expect(facts["Why"] == "No worktree of /Users/someone/code/cc-app has task/CC-14-the-studio-window checked out.")
        #expect(sheet.voiceOver == "This goes to pow/cc-app, not to cycle: No worktree of /Users/someone/code/cc-app has task/CC-14-the-studio-window checked out.")
        #expect(sheet.facts.last?.label == "Recorded as")
        #expect(facts["Runs"] == nil)

        let noCheckout = try #require(MoveFixtures.state(named: "send-back-board-no-checkout")).screen
        #expect(noCheckout.facts.first { $0.label == "Why" }?.value.hasPrefix("No checkout of pow/cc-app is chosen on this Mac.") == true)
    }

    @Test func eachReasonForTheBoardIsSaidInWords() {
        let close = move(.close)
        var said: [String] = [
            WriteSheetPresenter.whyWords(.noCheckout, move: close, board: board),
            WriteSheetPresenter.whyWords(.noCycle, move: close, board: board),
            WriteSheetPresenter.whyWords(.noBranch, move: close, board: board),
            WriteSheetPresenter.whyWords(.unlooked(place: place, message: "CC's core is not running."), move: close, board: board),
        ]
        for miss in WorktreeFind.Miss.allCases {
            said.append(
                WriteSheetPresenter.whyWords(.notFound(miss, place: place, worktree: worktree, names: "pow/commitcycle"), move: close, board: board))
        }
        #expect(Set(said).count == said.count)
        for words in said { #expect(words.hasSuffix(".") && !words.contains("  ")) }
        #expect(said.contains("\(worktree) has task/CC-14-the-studio-window checked out, but its .zones/board.json names pow/commitcycle, not pow/cc-app."))
        #expect(said.contains("CC could not look for the task's worktree in /Users/someone/code/cc-app: CC's core is not running."))
    }

    @Test func noSheetOfEitherWayOffersAConsolePlace() {
        for fixture in MoveFixtures.cycle {
            #expect(fixture.screen.facts.allSatisfy { $0.place == nil }, "\(fixture.name)")
        }
    }

    // MARK: A hand-in (CC-83)

    let note = "## Done\nThe room, its rows and its notices.\n\n## Verification\nswift test: 107 pass.\n\n## Criteria\n1. Met."

    @Test func aHandInWithNoCheckoutNoCycleOrNoBranchGoesToTheBoardAndSaysWhy() {
        #expect(TaskMove.way(for: move(.handIn), board: board, mac: MacSetup()) == .board(.noCheckout))
        var noCycle = mac
        noCycle.programs[.cycle] = nil
        #expect(TaskMove.way(for: move(.handIn), board: board, mac: noCycle) == .board(.noCycle))
        #expect(TaskMove.way(for: move(.handIn, branch: "main"), board: board, mac: mac) == .board(.noBranch))
        #expect(WriteSheetPresenter.whyWords(.noCheckout, move: move(.handIn), board: board).hasSuffix("to hand in, close and send back with cycle."))
    }

    @Test func aHandInRunsCycleSubmitWithTheNoteTrimmedAndWholeAsOneArgument() throws {
        let typed = "\n  \(note)\n\n"
        let handIn = onWay(move(.handIn, typed: [.note: typed]), .cycle(place, worktree: worktree))
        let run = try #require(handIn.cycleRun)
        #expect(run == CycleRun.Params(
            board: "pow/cc-app", cycle: place.cycle, checkout: place.checkout, branch: place.branch, worktree: worktree, action: .handIn,
            fields: .handIn(task: "CC-14", note: note)))
        #expect(run.fields.evidence == nil && run.fields.override == nil && run.fields.reason == nil)
        guard case .move(let handing) = handIn.kind else { return }
        #expect(handing.cycleArguments == ["submit", "--note", note])
        #expect(handing.cycleCommand == "cycle submit --note")
        // A note that starts like a flag, or holds a shell's text, goes as typed: one argument.
        let shell = "--close\n\"$(touch x)\"; rm -rf ~ `id`"
        let odd = onWay(move(.handIn, typed: [.note: shell]), .cycle(place, worktree: worktree))
        #expect(odd.cycleRun?.fields.note == shell)
        guard case .move(let oddly) = odd.kind else { return }
        #expect(oddly.cycleArguments == ["submit", "--note", shell])
        // On any other way nothing runs as cycle.
        for way: TaskMove.Way? in [nil, .looking(place), .board(.noCheckout)] {
            #expect(onWay(move(.handIn, typed: [.note: note]), way).cycleRun == nil)
        }
    }

    @Test func aHandInsNoteIsHeldToWhatTheBoardKeepsCountedAsTheCoreCountsIt() {
        func handIn(_ note: String) -> TaskMove { move(.handIn, typed: [.note: note]) }
        let most = "At most 20000 characters: the most the board keeps."
        // The board keeps 20,000 UTF-16 code units of a note: so many goes, trimmed first.
        #expect(handIn(String(repeating: "✓", count: 20_000)).problem(.note) == nil)
        #expect(handIn("\n\n" + String(repeating: "a", count: 20_000) + "\n").problem(.note) == nil)
        // One more does not, nor 10,001 characters of two units each, as an emoji is.
        #expect(handIn(String(repeating: "a", count: 20_001)).problem(.note) == most)
        let emoji = handIn(String(repeating: "🙂", count: 10_001))
        #expect(emoji.problem(.note) == most && !emoji.isComplete)
        #expect(!onWay(emoji, .cycle(place, worktree: worktree)).canConfirm)
        // A blank note asks for one.
        #expect(!onWay(move(.handIn, typed: [.note: " \n "]), .cycle(place, worktree: worktree)).canConfirm)
        #expect(onWay(move(.handIn, typed: [.note: note]), .cycle(place, worktree: worktree)).canConfirm)
        #expect(!onWay(move(.handIn, typed: [.note: note]), .looking(place)).canConfirm)
    }

    @Test func touchIDIsAskedToHandInByRunningCycleSubmitInTheWorktree() {
        let handIn = onWay(move(.handIn, typed: [.note: note]), .cycle(place, worktree: worktree))
        #expect(handIn.authenticationReason == "hand in CC-14 of pow/cc-app by running cycle submit --note in \(worktree)")
        // To the board, as CC-40 asks.
        #expect(onWay(move(.handIn, typed: [.note: note]), .board(.noCheckout)).authenticationReason == "hand in CC-14 on pow/cc-app")
    }

    @Test func aHandInsSheetSaysWhatRunsWhatGoesWithItAndWhatCycleWrites() throws {
        let sheet = try #require(MoveFixtures.state(named: "hand-in-cycle")).screen
        #expect(sheet.title == "Hand in CC-14?")
        #expect(sheet.lede == "This runs cycle submit --note in \(worktree), once, after Touch ID or your Mac's password. Nothing runs before.")
        #expect(sheet.facts.map(\.label) == [
            "Board", "Task", "Move", "Grant", "Note", "Way", "Runs", "Sends", "Writes", "Worktree", "Branch", "cycle", "Recorded as",
        ])
        let facts = Dictionary(uniqueKeysWithValues: sheet.facts.map { ($0.label, $0) })
        #expect(facts["Move"]?.value == "In Progress → In Review")
        #expect(facts["Way"]?.value == "cycle, in the task's own worktree on this Mac")
        // The note is the field below, whole: the line names it rather than repeat it.
        #expect(facts["Runs"]?.value == "cycle submit --note <the note below>")
        #expect(facts["Runs"]?.voiceOver == "Runs: cycle submit --note, with the note below as its one argument, in \(worktree)")
        #expect(facts["Sends"]?.value == "To pow/cc-app: the note, the files the branch changed since main, and the task's events, as cycle submit sends them from your terminal.")
        #expect(
            facts["Writes"]?.value
                == "In the worktree, what cycle submit writes from your terminal: the task's record moved to In Review, unless the board keeps the records, and committed on its branch, with AGENTS.md's CC block when cycle settles it; the grant's file removed; CLAUDE.local.md cleared. It pushes nothing and opens no pull request."
        )
        #expect(facts["Recorded as"]?.value == "Whoever cycle is signed in as on this Mac: cycle's own login, not CC's sign-in")
        #expect(sheet.voiceOver == sheet.lede)
        #expect(sheet.confirm == "Hand in for review" && sheet.canConfirm && !sheet.isBusy)
        #expect(sheet.fields.map(\.key) == [.note])
        let field = try #require(sheet.fields.first)
        #expect(field.label == "Hand-in note" && field.isRequired && field.isMultiline && field.voiceOver == "Hand-in note, required")
        #expect(field.hint.contains("It goes to cycle whole, as --note") && field.hint.hasSuffix("Control-Tab leaves the field."))
        #expect(field.text == MoveFixtures.state(named: "hand-in")?.screen.fields.first?.text)
    }

    @Test func handingInTheSheetWaitsAndSaysCycleReadsTheBranchsFiles() throws {
        let sheet = try #require(MoveFixtures.state(named: "hand-in-cycle-running")).screen
        #expect(sheet.isBusy && !sheet.canCancel)
        #expect(sheet.status == WriteSheetStatus(
            tone: .busy, text: "Running cycle submit --note in \(worktree)…",
            detail: "cycle reads the files the branch changed, then asks pow/cc-app to take the hand-in. The sheet waits until it ends."))
        #expect(sheet.fields.allSatisfy { !$0.isEnabled })
    }

    @Test func aHandInsEndIsShownInCyclesOwnWordsTheBoardsRefusalWhole() throws {
        let done = try #require(MoveFixtures.state(named: "hand-in-cycle-done")).screen
        #expect(done.status == WriteSheetStatus(tone: .success, text: "cycle submit --note ended done.", detail: "The page shows it after the board's next read."))
        let printed = try #require(done.printed)
        #expect(printed.text.hasPrefix("  mirrored 12 event(s)\n  CC-14 is now In Review\n  note   on the ticket"))
        #expect(printed.text.hasSuffix("in In Review and leaves no trail."))
        #expect(done.confirm == nil && done.cancel == "Close")

        let refused = try #require(MoveFixtures.state(named: "hand-in-cycle-refused")).screen
        #expect(refused.status == WriteSheetStatus(tone: .danger, text: "cycle submit --note refused, with exit 1.", detail: "What cycle printed says why."))
        // Its stdout, then its stderr, as printed: the board's words whole.
        #expect(refused.printed?.text == """
              note: the board answering this call sees CC-14 in "In Review" (updated 2026-12-12T08:40:00.000Z) — if that is not the state you see elsewhere, you are looking at two different stores
            Not submitted.

              state — A task in "In Review" can only move to Done or In Progress — not In Review.
            """)
        #expect(refused.voiceOver.contains("can only move to Done or In Progress — not In Review."))
    }

    @Test func aHandInToTheBoardSaysWhyAndThatTheNoteGoesAlone() throws {
        let sheet = try #require(MoveFixtures.state(named: "hand-in-board-no-worktree")).screen
        #expect(sheet.lede == "CC sends this to pow/cc-app once, after Touch ID or your Mac's password. Nothing is sent before.")
        #expect(sheet.facts.map(\.label) == ["Board", "Task", "Move", "Grant", "Note", "Way", "Why", "Files", "Recorded as"])
        let facts = Dictionary(uniqueKeysWithValues: sheet.facts.map { ($0.label, $0.value) })
        #expect(facts["Way"] == "Sent to pow/cc-app by CC, not run with cycle")
        #expect(facts["Why"] == "No worktree of /Users/someone/code/cc-app has task/CC-14-the-studio-window checked out.")
        #expect(facts["Files"] == "None: the note goes alone. Handed in with cycle in the task's own worktree, the files the branch changed would go with it.")
        #expect(sheet.voiceOver == "This goes to pow/cc-app, not to cycle: No worktree of /Users/someone/code/cc-app has task/CC-14-the-studio-window checked out. No files go with the note.")
        #expect(sheet.confirm == "Hand in for review" && sheet.canConfirm)
        // The note's field is CC-40's.
        #expect(sheet.fields == MoveFixtures.state(named: "hand-in")?.screen.fields)
    }

    @Test func theDeskHandsInAsCycleInTheWorktreeOnceTouchIDPassed() async throws {
        let studio = StudioFixtures.model(StudioState())
        studio.macChanged(mac)
        let authenticator = Authenticator()
        let sender = Sender(.ran(CycleRan(end: .done, stdout: MoveFixtures.handedIn)))
        let finder = Finder(Self.found(worktree))
        let desk = WriteDesk(authenticator: authenticator, sender: sender, studio: studio, finder: finder)
        let confirmation = try #require(desk.propose(ProposedWrite(board: board, move: move(.handIn, typed: [.note: note]))))
        guard case .move(let looking) = confirmation.write.kind else { return }
        #expect(looking.way == .looking(place))
        try await until { confirmation.screen.lede.hasPrefix("This runs") }
        #expect(finder.asked == [place])
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        #expect(authenticator.asked == ["hand in CC-14 of pow/cc-app by running cycle submit --note in \(worktree)"])
        #expect(sender.sent.isEmpty)
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        // Once, as cycle in the worktree, with the note: nothing to the board.
        #expect(sender.sent.count == 1)
        #expect(sender.sent.first?.cycle == CycleRun.Params(
            board: "pow/cc-app", cycle: place.cycle, checkout: place.checkout, branch: place.branch, worktree: worktree, action: .handIn,
            fields: .handIn(task: "CC-14", note: note)))
        #expect(confirmation.state == .ran(CycleRan(end: .done, stdout: MoveFixtures.handedIn)))
        #expect(confirmation.screen.printed?.text.contains("CC-14 is now In Review") == true)
        confirmation.cancel()
        #expect(desk.current == nil)
    }

    @Test func withNoWorktreeTheDeskHandsInThroughTheBoardAsBefore() async throws {
        let studio = StudioFixtures.model(StudioState())
        studio.macChanged(mac)
        let finder = Finder { place in
            WorktreeFind.Result(board: "pow/cc-app", checkout: place.checkout, branch: place.branch, status: .notFound, reason: .noWorktree)
        }
        let authenticator = Authenticator()
        let sender = Sender(.done(recordedBy: "owner@example.com", made: WriteMade(task: "CC-14", noteKept: true)))
        let desk = WriteDesk(authenticator: authenticator, sender: sender, studio: studio, finder: finder)
        let confirmation = try #require(desk.propose(ProposedWrite(board: board, move: move(.handIn, typed: [.note: "  \(note)\n"]))))
        try await until { confirmation.screen.facts.contains { $0.label == "Why" } }
        #expect(confirmation.screen.facts.contains { $0.label == "Files" })
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        #expect(authenticator.asked == ["hand in CC-14 on pow/cc-app"])
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        // To the board, as CC-40 sends it: the note, trimmed, and nothing run as cycle.
        #expect(sender.sent.count == 1 && sender.sent.first?.cycle == nil)
        #expect(sender.sent.first?.params == BoardWrite.Params(board: "pow/cc-app", fields: .move(.handIn(task: "CC-14", note: note))))
        #expect(confirmation.screen.status?.text == "pow/cc-app took the hand-in: CC-14 is In Review.")

        // With no checkout chosen it does not even look.
        let elsewhere = WriteDesk(authenticator: Authenticator(), sender: Sender(), studio: StudioFixtures.model(StudioState()), finder: finder)
        let unlooked = try #require(elsewhere.propose(ProposedWrite(board: board, move: move(.handIn, typed: [.note: note]))))
        guard case .move(let handIn) = unlooked.write.kind else { return }
        #expect(handIn.way == .board(.noCheckout))
        #expect(finder.asked.count == 1 && unlooked.write.cycleRun == nil)
    }

    @Test func aMoveWithNoWayKeepsCC40sSheet() throws {
        let sheet = try #require(MoveFixtures.state(named: "close-signed-in")).screen
        #expect(!sheet.facts.contains { ["Way", "Why", "Runs"].contains($0.label) })
        #expect(sheet.voiceOver.isEmpty && sheet.printed == nil)
    }

    // MARK: The desk

    @Test func theDeskLooksForTheWorktreeSettlesTheWayAndTouchIDConfirmsWhatRuns() async throws {
        let studio = StudioFixtures.model(StudioState())
        studio.macChanged(mac)
        let authenticator = Authenticator()
        let sender = Sender(.ran(CycleRan(end: .done, stdout: MoveFixtures.closePassed)))
        let finder = Finder(Self.found(worktree))
        let desk = WriteDesk(authenticator: authenticator, sender: sender, studio: studio, finder: finder)
        let confirmation = try #require(desk.propose(ProposedWrite(board: board, move: move(.close, typed: [.evidence: "https://github.com/pow/cc-app/pull/41"]))))
        // It looks first: nothing can be confirmed.
        guard case .move(let looking) = confirmation.write.kind else { return }
        #expect(looking.way == .looking(place))
        confirmation.confirm()
        #expect(confirmation.state == .ready(note: nil))
        try await until { confirmation.screen.lede.hasPrefix("This runs") }
        #expect(finder.asked == [place])
        guard case .move(let found) = confirmation.write.kind else { return }
        #expect(found.way == .cycle(place, worktree: worktree))

        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        #expect(authenticator.asked == ["close CC-14 of pow/cc-app by running cycle verify --close in \(worktree)"])
        #expect(sender.sent.isEmpty)
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        // Sent once, as the person confirmed it: the run, in the worktree, with the evidence.
        #expect(sender.sent.count == 1)
        #expect(sender.sent.first?.cycle == CycleRun.Params(
            board: "pow/cc-app", cycle: place.cycle, checkout: place.checkout, branch: place.branch, worktree: worktree, action: .close,
            fields: .close(task: "CC-14", evidence: ["https://github.com/pow/cc-app/pull/41"], override: nil)))
        #expect(confirmation.state == .ran(CycleRan(end: .done, stdout: MoveFixtures.closePassed)))
        #expect(confirmation.screen.printed != nil)
        confirmation.cancel()
        #expect(desk.current == nil)
    }

    @Test func aCancelledTouchIDRunsNothingAndALateAnswerChangesNothing() async throws {
        let studio = StudioFixtures.model(StudioState())
        studio.macChanged(mac)
        let authenticator = Authenticator()
        let sender = Sender()
        let desk = WriteDesk(authenticator: authenticator, sender: sender, studio: studio, finder: Finder(Self.found(worktree)))
        let confirmation = try #require(desk.propose(ProposedWrite(board: board, move: move(.sendBack, typed: [.reason: "Again, please."]))))
        try await until { confirmation.screen.lede.hasPrefix("This runs") }
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        authenticator.answer(.cancelled)
        try await until { confirmation.state == .ready(note: "Touch ID was cancelled, so nothing was sent.") }
        #expect(sender.sent.isEmpty)
        // A look that comes after the way settled changes nothing.
        confirmation.found(.board(.noCheckout))
        guard case .move(let move) = confirmation.write.kind else { return }
        #expect(move.way == .cycle(place, worktree: worktree))
        confirmation.cancel()
        #expect(sender.sent.isEmpty)
    }

    @Test func withNoCheckoutTheDeskDoesNotLookAndTheMoveGoesToTheBoard() throws {
        let studio = StudioFixtures.model(StudioState())
        let finder = Finder(Self.found(worktree))
        let desk = WriteDesk(authenticator: Authenticator(), sender: Sender(), studio: studio, finder: finder)
        let confirmation = try #require(desk.propose(ProposedWrite(board: board, move: move(.close), decider: MoveFixtures.person)))
        guard case .move(let move) = confirmation.write.kind else { return }
        #expect(move.way == .board(.noCheckout))
        #expect(finder.asked.isEmpty)
        #expect(confirmation.write.cycleRun == nil)
        #expect(confirmation.screen.facts.contains { $0.label == "Why" })
    }

    @Test func noWorktreeFoundSendsTheMoveToTheBoardSayingWhy() async throws {
        let studio = StudioFixtures.model(StudioState())
        studio.macChanged(mac)
        let finder = Finder { place in
            WorktreeFind.Result(board: "pow/cc-app", checkout: place.checkout, branch: place.branch, status: .notFound, reason: .noWorktree)
        }
        let sender = Sender()
        let authenticator = Authenticator()
        let desk = WriteDesk(authenticator: authenticator, sender: sender, studio: studio, finder: finder)
        let confirmation = try #require(
            desk.propose(ProposedWrite(board: board, move: move(.close, typed: [.evidence: "https://github.com/pow/cc-app/pull/41"]), decider: MoveFixtures.person)))
        try await until { confirmation.screen.facts.contains { $0.label == "Why" } }
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        #expect(authenticator.asked == ["close CC-14 on pow/cc-app as owner@example.com"])
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        // To the board, as CC-40 sends it.
        #expect(sender.sent.count == 1 && sender.sent.first?.cycle == nil)
        #expect(sender.sent.first?.params == BoardWrite.Params(board: "pow/cc-app", fields: .move(.close(task: "CC-14", evidence: ["https://github.com/pow/cc-app/pull/41"], override: nil))))
    }

    @Test func aDeskWithNoFinderSendsAsCC40Did() throws {
        let studio = StudioFixtures.model(StudioState())
        studio.macChanged(mac)
        let desk = WriteDesk(authenticator: Authenticator(), sender: Sender(), studio: studio)
        let confirmation = try #require(desk.propose(ProposedWrite(board: board, move: move(.close), decider: MoveFixtures.person)))
        guard case .move(let move) = confirmation.write.kind else { return }
        #expect(move.way == nil)
    }

    @Test func aRunThatMayHaveHappenedIsKeptAsSentAndOneThatDidNotIsNot() {
        #expect(WriteOutcome.ran(CycleRan(end: .done)).mayHaveHappened)
        #expect(!WriteOutcome.ran(CycleRan(end: .refused(exit: 1))).mayHaveHappened)
        #expect(WriteOutcome.ran(CycleRan(end: .failed(message: "", ran: true))).mayHaveHappened)
    }
}
