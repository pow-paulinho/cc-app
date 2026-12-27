import CCBoardView
import CCStudioModel
import Foundation

/// A session's start through the gate in each state the task names (CC-60), through the app's
/// own model at the Studio fixtures' clock: the confirmation sheet waiting for the person,
/// waiting for Touch ID, starting, started, refused by the gate in cycle's words, refused because
/// something is at the worktree, its fetch failed with the choice of the origin/main held,
/// claude not run, and no answer; a start again; a task's page offering a start, with and without
/// what it needs, and offering a start again; and the session's place, started, just started and
/// not heard of yet, refused, ended and with the core stopped. Then Codex (CC-65): the sheet that
/// lets the person choose Claude Code or Codex, with each chosen, and Start again with the
/// choice; a task's page offering either; and a Codex session's place. What the catalog draws,
/// and what the tests on Linux read.
public enum SessionStartFixtures {
    public static let ccApp = StudioFixtures.ccApp
    public static let home = SessionsFixtures.home
    public static let task = "CC-60"
    public static let title = "Start a scoped task's session through the gate, in a sibling worktree cut from origin/main"
    public static let checkout = "\(home)/code/cc-app"
    public static let worktree = "\(home)/code/cc-app-CC-60"
    public static let branch = "task/CC-60-start-a-scoped-task-s-session-through-th"
    /// The checkout chosen, claude found in a usual place, and cycle chosen.
    public static let mac = SessionsFixtures.mac
    /// CC-65: the same, with codex found too: a start may run either.
    public static let macWithCodex = SessionsFixtures.macWithCodex
    public static let claude = "\(home)/.local/bin/claude"
    public static let codex = "/opt/homebrew/bin/codex"

    // MARK: - The writes

    public static let params = SessionStart.Params(
        board: ccApp.description, task: task, checkout: checkout, claude: claude, cycle: "\(home)/tools/cycle")

    public static let start = ProposedWrite(board: ccApp, session: SessionStartWrite(params: params, title: title))

    public static let again: ProposedWrite = {
        var again = params
        again.kind = .again
        return ProposedWrite(board: ccApp, session: SessionStartWrite(params: again, title: title))
    }()

    /// The start once git's fetch failed, as the sheet waits again: from the origin/main held.
    public static let fromHeldMain: ProposedWrite = {
        var held = params
        held.kind = .fromHeldMain
        let failure = SessionStartWrite.FetchFailure(fetchFailed)
        return ProposedWrite(board: ccApp, session: SessionStartWrite(params: held, title: title, fetchFailure: failure))
    }()

    // MARK: - Codex's writes (CC-65)

    /// What a start may run while the app names both claude and codex.
    public static let engines: [SessionsView.Engine: String] = [.claude: claude, .codex: codex]

    /// A start, while the app names both: Claude Code chosen, as at first.
    public static let startEngines = ProposedWrite(board: ccApp, session: SessionStartWrite(params: params, title: title, engines: engines))

    /// The same, with Codex chosen.
    public static let startCodex: ProposedWrite = {
        var write = SessionStartWrite(params: params, title: title, engines: engines)
        write = write.running(.codex) ?? write
        return ProposedWrite(board: ccApp, session: write)
    }()

    /// Start again, while the app names both: Codex chosen, as the task's last session ran it.
    public static let againCodex: ProposedWrite = {
        var again = params
        again.kind = .again
        var write = SessionStartWrite(params: again, title: title, engines: engines)
        write = write.running(.codex) ?? write
        return ProposedWrite(board: ccApp, session: write)
    }()

    // MARK: - The core's answers, as its fixtures say them

    public static let started = SessionStart.Result(
        board: ccApp.description, task: task, status: .started, worktree: worktree, terminal: "t3", branch: branch,
        printed: "\nCC-60 is In Progress on `\(branch)`\n")

    /// cycle's words, as it printed them, for a task whose spec the gate refuses.
    public static let gateWords =
        "\nCC-60 was not started:\n\n  acceptance_criteria — the task names no acceptance criterion the gate can check\n\n"
        + "The task is in Todo, and this shell is now on `\(branch)` — the branch its grant binds when it starts.\n"
        + "Fix what the gate named (approvals go through the board), then re-run it: `cycle start CC-60`.\n\n"

    public static let refusedGate = SessionStart.Result(
        board: ccApp.description, task: task, status: .refused, step: .gate,
        message: "cycle start CC-60 ended with exit 1: the gate did not start it. The worktree is kept.", worktree: worktree,
        printed: gateWords)

    public static let worktreeExists = SessionStart.Result(
        board: ccApp.description, task: task, status: .refused, step: .check, reason: .worktreeExists,
        message: "Something is already at CC-60's worktree. CC cuts a session's worktree only where nothing is, and never removes one.",
        worktree: worktree)

    public static let fetchFailed = SessionStart.Result(
        board: ccApp.description, task: task, status: .failed, step: .fetch,
        message: "git fetch origin main ended with exit 128: nothing was made.", worktree: worktree,
        printed:
            "git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository.\n\nPlease make sure you have the correct access rights\nand the repository exists.\n",
        originMain: "6d5df08c1e2a3b4c5d6e7f8091a2b3c4d5e6f708")

    public static let claudeFailed = SessionStart.Result(
        board: ccApp.description, task: task, status: .failed, step: .claude,
        message: "herdr-core did not start claude, after the gate started CC-60. The worktree is kept.", worktree: worktree,
        printed: "herdr-core refused: spawn_failed")

    /// CC-65: a Codex session's start that started, in herdr-core's terminal t5.
    public static let startedCodex = SessionStart.Result(
        board: ccApp.description, task: task, status: .started, worktree: worktree, terminal: "t5", branch: branch,
        printed: "\nCC-60 is In Progress on `\(branch)`\n", engine: .codex)

    /// What the writer makes of an answer: done, with the answer.
    public static func made(_ answer: SessionStart.Result) -> WriteMade {
        var made = WriteMade()
        made.session = answer
        return made
    }

    // MARK: - The sheet

    /// Every state of the sheet, in the order the catalog draws them.
    public static let sheets: [WriteFixtures.State] = [
        WriteFixtures.State(name: "session-start", write: start, recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(name: "session-start-authenticating", write: start, recorder: nil, state: .authenticating),
        WriteFixtures.State(name: "session-start-sending", write: start, recorder: nil, state: .sending),
        WriteFixtures.State(name: "session-start-started", write: start, recorder: nil, state: .done(recordedBy: nil, made: made(started))),
        WriteFixtures.State(
            name: "session-start-refused-gate", write: start, recorder: nil, state: .done(recordedBy: nil, made: made(refusedGate))),
        WriteFixtures.State(
            name: "session-start-worktree-exists", write: start, recorder: nil, state: .done(recordedBy: nil, made: made(worktreeExists))),
        WriteFixtures.State(name: "session-start-fetch-failed", write: fromHeldMain, recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(
            name: "session-start-claude-failed", write: start, recorder: nil, state: .done(recordedBy: nil, made: made(claudeFailed))),
        WriteFixtures.State(
            name: "session-start-no-answer", write: start, recorder: nil,
            state: .failed(
                message: "The core did not answer within 61 s. The session may have started: Agent sessions shows it if it did.", sent: true)),
        WriteFixtures.State(name: "session-again", write: again, recorder: nil, state: .ready(note: nil)),
        // CC-65: the engine, while the app names both claude and codex.
        WriteFixtures.State(name: "session-start-engine", write: startEngines, recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(name: "session-start-codex", write: startCodex, recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(name: "session-again-engine", write: againCodex, recorder: nil, state: .ready(note: nil)),
    ]

    /// A sheet's state by name.
    public static func sheet(named name: String) -> WriteFixtures.State? {
        sheets.first { $0.name == name }
    }

    // MARK: - The pages

    /// Every state of a task's page and the session's place, by name, in the order the catalog
    /// draws them.
    public static let named: [(name: String, state: StudioState)] = [
        ("session-offer-start", taskPage(state: "Todo")),
        ("session-offer-needs", taskPage(state: "Todo", mac: SessionsFixtures.notFound)),
        ("session-offer-again", taskPage(state: "In Progress", sessions: ended)),
        ("session-place-started", place(state: "In Progress", sessions: working, ending: .answered(started))),
        // Opened from the sheet once it started: the board not read again, nor the session heard of yet.
        ("session-place-just-started", place(state: "Todo", sessions: SessionsFixtures.none, ending: .answered(started))),
        ("session-place-refused", place(state: "Todo", sessions: SessionsFixtures.none, ending: .answered(refusedGate))),
        ("session-place-ended", place(state: "In Progress", sessions: ended)),
        ("session-place-core-stopped", coreStopped()),
        // CC-65: a start that may run either, and a Codex session's place.
        ("session-offer-engines", taskPage(state: "Todo", mac: macWithCodex)),
        ("session-place-codex", place(state: "In Progress", sessions: workingCodex, mac: macWithCodex, ending: .answered(startedCodex))),
    ]

    /// A state by name.
    public static func state(named name: String) -> StudioState? {
        named.first { $0.name == name }?.state
    }

    /// The session claude runs in CC-60's worktree, in herdr-core's terminal t3, working for 4 minutes.
    public static let session = SessionsFixtures.session(
        "9d2f4b6a-1c3e-4a5b-8d7f-0e2c4a6b8d10", cwd: worktree, branch: branch, board: ccApp, task: task, startedBy: .cc, terminal: "t3",
        state: .working, ago: 4 * 60, pid: 61204)

    /// This Mac's sessions with CC-60's working.
    public static let working: SessionsView.Snapshot = {
        var view = SessionsFixtures.none
        view.sessions = SessionsView.Sessions(rows: [session])
        view.herdr = SessionsView.Herdr(status: .running, terminals: 1)
        return view
    }()

    /// CC-65: Codex in CC-60's worktree, in herdr-core's terminal t5, waiting 1 minute for the
    /// person to sign in.
    public static let codexSession = SessionsFixtures.session(
        "codex:61877", engine: .codex, cwd: worktree, branch: branch, board: ccApp, task: task, startedBy: .cc, terminal: "t5",
        state: .waiting, waitingFor: .auth, ago: 60, pid: 61877, heardFrom: .herdr)

    /// This Mac's sessions with CC-60's Codex session waiting.
    public static let workingCodex: SessionsView.Snapshot = {
        var view = SessionsFixtures.none
        view.sessions = SessionsView.Sessions(rows: [codexSession])
        view.herdr = SessionsView.Herdr(status: .running, terminals: 1)
        return view
    }()

    /// This Mac's sessions with CC-60's ended 25 minutes ago.
    public static let ended: SessionsView.Snapshot = {
        var view = SessionsFixtures.none
        var gone = session
        gone.state = .ended
        gone.since = StudioFixtures.iso(-25 * 60)
        view.sessions = SessionsView.Sessions(rows: [gone])
        return view
    }()

    /// pow/cc-app's lists with CC-60 in `state`: In Progress with a grant of 3 h 12 min, or in Todo.
    static func view(_ state: String) -> BoardView.Snapshot {
        var view = StudioFixtures.ccAppView()
        if state == "In Progress" {
            var rows = view.inProgress?.rows ?? []
            rows.insert(
                BoardView.InProgressTask(
                    id: task, title: title, planId: "P-1", planItem: "15",
                    grant: .granted(expires: StudioFixtures.iso(3 * 3600 + 12 * 60), zones: BoardView.Rows(rows: []))), at: 0)
            view.inProgress = BoardView.Rows(rows: rows)
        } else {
            view.todo = BoardView.Rows(rows: [BoardView.TodoTask(id: task, title: title, priority: .high, createdAt: StudioFixtures.iso(-86_400))])
        }
        return view
    }

    /// CC-60's page as the core reads it, in `state`.
    static func taskRead(_ state: String) -> PageView.TaskPage {
        var page = TaskFormFixtures.todoTask()
        page.id = task
        page.title = title
        page.state = state
        page.topics = .init(rows: ["backend", "frontend", "security"])
        page.goal = "On a scoped task in Todo, its page and ⌘K offer Start a session…, and the core starts it through the gate."
        page.zones = .init(rows: [])
        if state == "In Progress" { page.branch = branch }
        return page
    }

    /// Both boards read with CC-60 in `state`, this Mac's sessions as `sessions` and the programs
    /// as `mac`, and how CC-60's last start ended.
    static func read(
        _ state: String, sessions: SessionsView.Snapshot?, mac: MacSetup, ending: SessionStartEnding? = nil
    ) -> StudioState {
        var studio = StudioFixtures.read([StudioFixtures.commitcycleView(), view(state)], showing: ccApp)
        if let sessions { studio.receiveSessions(sessions) }
        studio.macChanged(mac)
        switch ending {
        case .answered(let answer): studio.wrote(start, .done(recordedBy: nil, made: made(answer)))
        case .unanswered(let message, let sent): studio.wrote(start, .failed(message: message, sent: sent))
        case nil: break
        }
        return studio
    }

    /// CC-60's page, read, open over pow/cc-app's room.
    public static func taskPage(
        state: String, sessions: SessionsView.Snapshot? = SessionsFixtures.none, mac: MacSetup = mac, ending: SessionStartEnding? = nil
    ) -> StudioState {
        var studio = read(state, sessions: sessions, mac: mac, ending: ending)
        let place = Place.task(ccApp, task)
        studio.open(place)
        if let address = place.page {
            studio.receive(
                PageView.Snapshot(
                    page: "page-60", board: address.board, place: address.place, state: .content, lastOkAt: StudioFixtures.iso(-9),
                    task: taskRead(state)))
        }
        return studio
    }

    /// CC-60's session's place, opened from its page.
    public static func place(
        state: String, sessions: SessionsView.Snapshot?, mac: MacSetup = mac, ending: SessionStartEnding? = nil
    ) -> StudioState {
        var studio = taskPage(state: state, sessions: sessions, mac: mac, ending: ending)
        studio.open(.session(ccApp, task))
        return studio
    }

    /// The core stopped once the session started: the place reads no session until it runs.
    static func coreStopped() -> StudioState {
        var studio = place(state: "In Progress", sessions: working, ending: .answered(started))
        studio.coreChanged(.stopped)
        return studio
    }
}
