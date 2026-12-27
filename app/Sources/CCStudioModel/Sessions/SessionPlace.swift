import CCBoardView
import CCSessions
import Foundation

// A task's session on this Mac (CC-60): its place, ``Place/session(_:_:)``, and the offers that
// start one, on a task's page and in ⌘K. Each offer proposes a write the confirmation sheet sends
// only once the person confirmed it behind Touch ID or the Mac's password; while the app lacks
// the board's checkout on this Mac, claude or cycle, it says which, and opens the sessions page
// to choose it. Nothing here starts, stops or types into a session.
//
// CC-65: the session may be Codex's, and the place names its engine; a start runs claude or
// codex, the one the app names, or the one the person chooses in the sheet when it names both.

/// What the pages know of this Mac for a session's start (CC-60): the board's checkout and the
/// programs, the sessions the core reports, and how the last start of each task ended.
public struct PageSessions: Sendable {
    public var mac: MacSetup
    /// The sessions the core reported last: nil until it has, and while it is not running.
    public var rows: [SessionsView.Session]?
    /// How the last start of each task ended, by board and task.
    public var starts: [BoardName: [String: SessionStartEnding]]

    public init(mac: MacSetup = MacSetup(), rows: [SessionsView.Session]? = nil, starts: [BoardName: [String: SessionStartEnding]] = [:]) {
        self.mac = mac
        self.rows = rows
        self.starts = starts
    }

    /// How the last start of `task` on `board` ended, since the app started.
    public func start(_ board: BoardName, task: String) -> SessionStartEnding? {
        starts[board]?[task]
    }

    /// The worktree of `task` on `board`: the one its last start named, or the one the core cuts
    /// beside the board's checkout; nil while neither is known.
    public func worktree(_ board: BoardName, task: String) -> String? {
        if let worktree = start(board, task: task)?.answer?.worktree { return worktree }
        return mac.checkouts[board].map { SessionStart.worktree(checkout: $0, task: task) }
    }

    /// The session that works in `worktree` now, or in a folder inside it: nil when none does.
    public func session(workingIn worktree: String) -> SessionsView.Session? {
        rows?.first { session in
            session.state != .ended && (session.cwd == worktree || session.cwd.hasPrefix(worktree + "/"))
        }
    }

    /// The session of `task` on `board` the place shows: the one working in its worktree, or
    /// else the newest the core reported of the task, ended or not.
    public func session(_ board: BoardName, task: String) -> SessionsView.Session? {
        if let worktree = worktree(board, task: task), let working = session(workingIn: worktree) { return working }
        return rows?.first { $0.board == board.description && $0.task == task }
    }

    /// The last start of `task` on `board`, when it started since the app started and the core
    /// reports no session in its worktree yet: claude is starting, and its hooks or `claude
    /// agents` have not told the core of it; or codex is, and herdr-core has not listed its
    /// terminal yet (CC-65). Nil otherwise.
    public func startedUnheard(_ board: BoardName, task: String) -> SessionStart.Result? {
        guard let answer = start(board, task: task)?.answer, answer.status == .started, let worktree = answer.worktree else { return nil }
        guard rows?.contains(where: { $0.cwd == worktree || $0.cwd.hasPrefix(worktree + "/") }) != true else { return nil }
        return answer
    }
}

extension StudioState {
    /// What the pages know of this Mac for a session's start (CC-60).
    public var pageSessions: PageSessions {
        PageSessions(mac: mac, rows: core.isRunning ? sessions?.sessions.rows : nil, starts: sessionStarts)
    }
}

/// Where a session's terminal goes on its page (CC-60). Since CC-61 the slot holds the terminal
/// itself, which the core attaches, while the core lists a session in it; otherwise it says
/// where claude runs. The person types in it; CC for Mac never does.
public struct SessionTerminalSlot: Equatable, Sendable {
    /// herdr-core's address of the terminal claude runs in, as `t3`: nil while the session runs
    /// in none of CC's.
    public let terminal: String?
    /// 'You can type here; CC for Mac never does.'
    public let typing: String
    /// Where claude runs, and when its terminal shows here.
    public let text: String
    public let voiceOver: String
    /// CC-61: the terminal the slot shows, which the core attaches: the one a session the core
    /// lists runs in, until the session ends. Nil while the core lists none in it, as while
    /// claude has just started and has not told CC of it: the core attaches no other.
    public let live: String?

    public init(terminal: String?, typing: String, text: String, voiceOver: String, live: String? = nil) {
        self.terminal = terminal
        self.typing = typing
        self.text = text
        self.voiceOver = voiceOver
        self.live = live
    }
}

/// A task's session's page (CC-60): the board and the task, the task's state on the board and
/// its grant's time left, the session's state as the core reports it, its branch, its worktree
/// and the herdr-core terminal it runs in, and the slot of that terminal. It offers Start again
/// while the task is In Progress and nothing works in its worktree, and shows how the last start
/// ended when it did not start. Nothing on it types into the session.
public enum SessionPlacePresenter {
    /// The words beside the terminal, as the task names them.
    public static let typing = "You can type here; CC for Mac never does."

    /// The eyebrow and the title, and what the loading line calls the page: the task's id until
    /// its title is known.
    public static func header(_ task: String, title: String?) -> (eyebrow: String, title: String, what: String) {
        guard let title else { return ("Session", task, "\(task)'s session") }
        return ("\(task) · Session", title, "\(task)'s session")
    }

    /// The page of a place, or nil for a place that is not this page.
    public static func screen(_ place: Place, state: StudioState, around: PagePresenter.Around, context: StudioContext) -> PageScreen? {
        guard case .session(let board, let task) = place else { return nil }
        let view = state.views[board]?.view
        let read = state.read(.task(board, task))?.task
        let title = Self.title(task, view: view, read: read)
        let header = header(task, title: title)
        let sessions = around.sessions
        let running = around.core.isRunning
        let session = sessions.session(board, task: task)
        let worktree = sessions.worktree(board, task: task)
        let working = worktree.flatMap { sessions.session(workingIn: $0) }
        let ending = sessions.start(board, task: task)
        let unheard = sessions.startedUnheard(board, task: task)
        let taskState = SessionsPresenter.boardState(task, in: view) ?? read?.state

        var notice: Notice?
        var loading: RoomLoading?
        if !running {
            notice = Notice(tone: .warning, text: "CC's core is not running, so this Mac's sessions are not read until it runs.", button: nil)
        } else if sessions.rows == nil {
            loading = RoomLoading(text: "Reading this Mac's sessions…", isBusy: true)
        }

        var blocks: [PageBlock] = [
            .facts(
                facts(
                    board, task: task, title: title, taskState: taskState, view: view, session: session, worktree: worktree,
                    ending: ending, running: running, read: sessions.rows != nil, context: context))
        ]
        // Start again, or a start, while nothing works in the worktree, and no start that
        // started is still to be heard of: through the sheet.
        if running, working == nil, unheard == nil, let offer = SessionOfferPresenter.offer(taskState: taskState, worktree: worktree) {
            // CC-65: Start again runs what ran last, when the app still names it.
            blocks += SessionOfferPresenter.blocks(offer, board: board, task: task, title: title, mac: sessions.mac, engine: session?.engine)
        }
        var sections = [PageSection(id: "session", title: "Session", blocks: blocks)]
        if working == nil, let last = SessionOfferPresenter.lastStart(ending) { sections.append(last) }

        var chips: [Chip] = []
        if let taskState { chips.append(Chip(text: taskState, tone: PagePresenter.tone(ofTask: taskState), voiceOver: "Task: \(taskState)")) }
        if let session, running {
            let chip = SessionsPresenter.stateChip(session.state)
            chips.append(Chip(text: chip.text, tone: chip.tone, voiceOver: "Session: \(chip.text)"))
        }
        var page = PageScreen(
            place: place, back: PagePresenter.back(to: around.under), eyebrow: header.eyebrow, title: header.title,
            voiceOver: "\(header.eyebrow). \(header.title)", lastRead: nil, chips: chips, notice: notice, loading: loading, empty: nil,
            sections: sections)
        page.terminal = terminalSlot(session: running ? session : nil, ending: ending)
        return page
    }

    /// The task's title: as the board's lists name it, or its page read it.
    static func title(_ task: String, view: BoardView.Snapshot?, read: PageView.TaskPage?) -> String? {
        if let row = view?.inProgress?.rows.first(where: { $0.id == task }) { return row.title }
        if let row = view?.inReview?.rows.first(where: { $0.id == task }) { return row.title }
        if let row = view?.todo?.rows.first(where: { $0.id == task }) { return row.title }
        return read?.title
    }

    /// The grant's time left, from the board's lists, as a grant words it: '3h 12m left',
    /// 'Expired', 'No expiry', 'None'; nil when the lists hold no grant of the task. Its zones'
    /// grants count, the first to end first, as the room's row counts them.
    static func grant(_ task: String, view: BoardView.Snapshot?, context: StudioContext) -> String? {
        guard let grant = view?.inProgress?.rows.first(where: { $0.id == task })?.grant else { return nil }
        switch grant {
        case .unread: return "Not read yet"
        case .noGrant: return "None"
        case .granted(let expires, let zones):
            let ends = ([expires] + zones.rows.map(\.expires)).compactMap { $0.flatMap(PairingPresenter.date) }
            guard let end = ends.min() else { return "No expiry" }
            return StudioPresenter.left(until: end, now: context.now)?.uppercasedFirst ?? "Expired"
        }
    }

    /// The page's facts: the board, the task, its state and grant, the session's state and its
    /// engine (CC-65), its branch, its worktree and its terminal.
    static func facts(
        _ board: BoardName, task: String, title: String?, taskState: String?, view: BoardView.Snapshot?, session: SessionsView.Session?,
        worktree: String?, ending: SessionStartEnding?, running: Bool, read: Bool, context: StudioContext
    ) -> [PageFact] {
        let answer = ending?.answer
        let sessionWords: String
        if !running {
            sessionWords = "Not read while CC's core is stopped"
        } else if let session {
            sessionWords = SessionsPresenter.stateWords(session, context: context)
        } else if answer?.status == .started {
            sessionWords =
                answer?.engine == .codex
                ? "Started: Agent sessions lists it once herdr-core lists its terminal" : "Started: Agent sessions lists it once claude tells CC of it"
        } else {
            sessionWords = read ? "None works in the worktree now" : "Not read yet"
        }
        let grant =
            grant(task, view: view, context: context) ?? (taskState == "In Progress" || taskState == nil ? "Not read yet" : "None: \(task) is not In Progress")
        let terminal: String
        if let id = (running ? session?.terminal : nil) ?? (answer?.status == .started ? answer?.terminal : nil) {
            terminal = "\(id), in CC's herdr-core"
        } else if running, let session, session.startedBy != .cc {
            terminal = "None of CC's: this session started outside CC"
        } else {
            terminal = "None yet"
        }
        // CC-65: the session's engine, or the one a start that started runs: Claude Code's says none.
        let engine = (running ? session?.engine : nil) ?? (answer?.status == .started ? answer?.engine ?? .claude : nil)
        var facts = [
            PageFact(label: "Board", value: board.description),
            PageFact(label: "Task", value: title.map { "\(task) · \($0)" } ?? task, place: .task(board, task)),
            PageFact(label: "Task state", value: taskState ?? "Not read yet"),
            PageFact(label: "Grant", value: grant),
            PageFact(label: "Session", value: sessionWords),
        ]
        if let engine { facts.append(PageFact(label: "Engine", value: SessionsPresenter.engineName(engine))) }
        return facts + [
            PageFact(label: "Branch", value: (running ? session?.branch : nil) ?? answer?.branch ?? "Not known yet"),
            worktree.map { PageFact(label: "Worktree", value: $0) }
                ?? PageFact(
                    label: "Worktree", value: "None yet: choose the checkout of \(board) on this Mac", place: .sessions(board),
                    voiceOver: "Worktree: none yet. Choose the checkout of \(board) on this Mac, on Agent sessions"),
            PageFact(label: "Terminal", value: terminal),
        ]
    }

    /// The terminal's slot: the terminal itself while the core lists a session in it (CC-61),
    /// and where claude, or codex (CC-65), runs.
    static func terminalSlot(session: SessionsView.Session?, ending: SessionStartEnding?) -> SessionTerminalSlot {
        let answer = ending?.answer
        let terminal = session?.terminal ?? (answer?.status == .started ? answer?.terminal : nil)
        // CC-61: the core attaches only a terminal a session it lists runs in, until it ends.
        let live = session?.state == .ended ? nil : session?.terminal
        // CC-65: the program the session runs, or the one a start that started runs.
        let program = SessionsPresenter.programName(session?.engine ?? answer?.engine ?? .claude)
        let text: String
        if let live {
            text =
                "\(program) runs in herdr-core's terminal \(live), which CC started for it. The session runs on in herdr-core when you leave this page or quit CC for Mac."
        } else if session?.state == .ended {
            text = "The session has ended. A session's terminal shows here while it runs in the worktree."
        } else if let terminal {
            text = "\(program) runs in herdr-core's terminal \(terminal), which CC started for it. Its terminal shows here once Agent sessions lists it."
        } else if let session, session.startedBy != .cc {
            text = "This session runs in no terminal of CC's: type in the terminal it runs in."
        } else {
            text = "The session's terminal will be here once a session runs in the worktree."
        }
        return SessionTerminalSlot(terminal: terminal, typing: typing, text: text, voiceOver: "Terminal. \(text) \(typing)", live: live)
    }
}

/// What a task's page offers for its session (CC-60), and ⌘K for a task in Todo: Start a
/// session… in Todo; Start again… In Progress while nothing works in its worktree; the session
/// itself while one does. Each start opens the confirmation sheet; none sends anything itself.
public enum SessionOfferPresenter {
    public static let start = "Start a session…"
    public static let again = "Start again…"

    /// What a task offers to start.
    public enum Offer: Sendable, Equatable {
        /// A start, through the gate: a task in Todo.
        case start
        /// claude, or codex, alone, in the worktree the core cut: a task In Progress.
        case again
    }

    /// What a task in `taskState` offers, while nothing works in its worktree: nil in any state
    /// but Todo and In Progress, and In Progress while the app knows no worktree of it, as no
    /// checkout of the board is chosen: Start again is for a worktree CC cut beside one.
    public static func offer(taskState: String?, worktree: String?) -> Offer? {
        switch taskState {
        case "Todo": .start
        case "In Progress": worktree == nil ? nil : .again
        default: nil
        }
    }

    /// What a start lacks, in words: 'the checkout of pow/cc-app, claude or codex, and cycle'.
    /// 'claude or codex' stands between commas, so that its 'or' is not read with the 'and'.
    static func needsWords(_ needs: [SessionStartNeed], board: BoardName) -> String {
        let words = needs.map { need in
            switch need {
            case .checkout: "the checkout of \(board)"
            case .agent: "claude or codex"
            case .cycle: "cycle"
            }
        }
        guard words.count > 1, needs.contains(.agent), let last = words.last else { return SessionsPresenter.listed(words, or: false) }
        return "\(words.dropLast().joined(separator: ", ")), and \(last)"
    }

    /// What a start may run, in words: 'claude', 'codex', or, while the app names both or
    /// neither, 'claude or codex' (CC-65).
    static func programsWords(_ mac: MacSetup) -> String {
        let engines = mac.startEngines
        guard engines.count == 1, let engine = engines.keys.first else { return "claude or codex" }
        return SessionsPresenter.programName(engine)
    }

    /// The offer's write: nil while the app lacks what a start needs. It runs `engine` when the
    /// app names its program, and offers the choice between claude and codex when it names both
    /// (CC-65).
    public static func write(
        _ offer: Offer, board: BoardName, task: String, title: String?, mac: MacSetup, engine: SessionsView.Engine? = nil
    ) -> ProposedWrite? {
        guard let params = mac.startParams(board, task: task, kind: offer == .start ? .start : .again, engine: engine) else { return nil }
        return ProposedWrite(board: board, session: SessionStartWrite(params: params, title: title, engines: mac.startEngines))
    }

    /// The offer, as a page shows it: its button, which opens the confirmation sheet; or, while
    /// the app lacks what a start needs, a row that says which and opens the sessions page.
    public static func blocks(
        _ offer: Offer, board: BoardName, task: String, title: String?, mac: MacSetup, engine: SessionsView.Engine? = nil
    ) -> [PageBlock] {
        let text = offer == .start ? start : again
        guard let write = write(offer, board: board, task: task, title: title, mac: mac, engine: engine) else {
            let needs = needsWords(mac.startNeeds(board), board: board)
            let line = "First choose \(needs) on this Mac, on Agent sessions."
            let what = offer == .start ? "Start a session for \(task)" : "Start \(task)'s session again"
            return [
                .rows([
                    PageRow(
                        id: "start-needs", title: text, lines: [line], voiceOver: "\(what). \(line) Opens Agent sessions",
                        place: .sessions(board))
                ])
            ]
        }
        let voiceOver =
            offer == .start
            ? "Start a session for \(task) in a worktree of its own. The sheet shows what runs, after \(WriteSheetPresenter.confirmation)"
            : "Start \(task)'s session again: \(programsWords(mac)) alone, in its worktree, after \(WriteSheetPresenter.confirmation)"
        return [.writes([DecisionButton(text: text, voiceOver: voiceOver, write: write, emphasis: .primary)])]
    }

    /// The task's page with its Session part, after its facts and its moves: nil while the core
    /// is not running, the board does not take the key or nothing reads it, and for a task that
    /// offers nothing and has no session.
    static func withOffer(_ screen: PageScreen, read: PageView.Snapshot?, around: PagePresenter.Around, context: StudioContext) -> PageScreen {
        guard let board = screen.place.board, case .task = screen.place, let task = read?.task,
            let section = section(task, board: board, around: around, context: context)
        else { return screen }
        var sections = screen.sections
        let after = sections.firstIndex { $0.id == "moves" } ?? (sections.isEmpty ? -1 : 0)
        sections.insert(section, at: after + 1)
        var page = PageScreen(
            place: screen.place, back: screen.back, eyebrow: screen.eyebrow, title: screen.title, voiceOver: screen.voiceOver,
            lastRead: screen.lastRead, chips: screen.chips, notice: screen.notice, loading: screen.loading, empty: screen.empty,
            sections: sections, copies: screen.copies, board: screen.board, actions: screen.actions, plan: screen.plan)
        page.terminal = screen.terminal
        return page
    }

    /// A task's Session part: the session working in its worktree, which opens its place; or the
    /// offer its state allows, with how its last start ended when it did not start.
    static func section(_ task: PageView.TaskPage, board: BoardName, around: PagePresenter.Around, context: StudioContext) -> PageSection? {
        guard around.core.isRunning, !around.isNotPaired, !around.isUnheld else { return nil }
        let sessions = around.sessions
        let worktree = sessions.worktree(board, task: task.id)
        if let worktree, let working = sessions.session(workingIn: worktree) {
            let state = SessionsPresenter.stateChip(working.state)
            let words = SessionsPresenter.stateWords(working, context: context)
            let row = PageRow(
                id: "session", title: SessionsPresenter.agentName(working), lines: [words], code: [working.cwd], chip: state,
                voiceOver: "\(SessionsPresenter.agentName(working)), \(state.text). \(words). Opens \(task.id)'s session",
                place: .session(board, task.id))
            return PageSection(id: "session", title: "Session", blocks: [.rows([row])])
        }
        // Started since the app started, and not heard of yet: its place, and no second start.
        if let started = sessions.startedUnheard(board, task: task.id) {
            let terminal = started.terminal.map { " in herdr-core's terminal \($0)" } ?? ""
            let line =
                started.engine == .codex
                ? "codex runs\(terminal). Agent sessions lists it once herdr-core lists its terminal."
                : "claude runs\(terminal). Agent sessions lists it once claude tells CC of it."
            let row = PageRow(
                id: "session", title: "Started through CC", lines: [line], code: [started.worktree].compactMap { $0 },
                voiceOver: "Started through CC. \(line) Opens \(task.id)'s session", place: .session(board, task.id))
            return PageSection(id: "session", title: "Session", blocks: [.rows([row])])
        }
        guard let offer = offer(taskState: task.state, worktree: worktree) else { return nil }
        let programs = programsWords(sessions.mac)
        var blocks: [PageBlock] = []
        switch offer {
        case .start:
            blocks.append(
                .text(
                    "Start \(programs) for \(task.id) in a worktree of its own, cut from origin/main beside the board's checkout. cycle start runs there first, and the gate decides."
                ))
            if let worktree { blocks.append(.facts([PageFact(label: "Worktree", value: worktree)])) }
        case .again:
            blocks.append(
                .text(
                    "No session works in \(task.id)'s worktree now. Start again runs \(programs) alone there: nothing is fetched, cut or asked of the gate again."
                ))
            if let worktree { blocks.append(.facts([PageFact(label: "Worktree", value: worktree)])) }
        }
        // CC-65: Start again runs what ran last, when the app still names it.
        let last = sessions.session(board, task: task.id)?.engine
        blocks += Self.blocks(offer, board: board, task: task.id, title: task.title, mac: sessions.mac, engine: last)
        if let ending = sessions.start(board, task: task.id), let last = lastStartBlocks(ending) { blocks += last }
        return PageSection(id: "session", title: "Session", blocks: blocks)
    }

    /// How the last start ended, when it did not start: the line the sheet said, and the words
    /// the program printed, as it printed them.
    static func lastStartBlocks(_ ending: SessionStartEnding) -> [PageBlock]? {
        let status: WriteSheetStatus
        switch ending {
        case .answered(let answer):
            guard answer.status != .started else { return nil }
            status = SessionStartSheetPresenter.ended(answer)
        case .unanswered(let message, _):
            status = WriteSheetStatus(
                tone: .warning, text: "No answer came back from CC's core for the last start: the session may have started.",
                detail: message)
        }
        let lines = status.detail.map { $0.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) } ?? []
        let row = PageRow(
            id: "last-start", eyebrow: "Last start", title: status.text, code: lines,
            chip: Chip(text: chipText(ending), tone: status.tone == .danger ? .danger : .warning),
            voiceOver: (["Last start", status.text] + [status.detail].compactMap { $0 }).joined(separator: ". "))
        return [.rows([row])]
    }

    static func chipText(_ ending: SessionStartEnding) -> String {
        switch ending.answer?.status {
        case .refused: "Refused"
        case .failed: "Failed"
        case .started, nil: "No answer"
        }
    }

    /// The session place's part of how the last start ended, when it did not start.
    static func lastStart(_ ending: SessionStartEnding?) -> PageSection? {
        guard let ending, let blocks = lastStartBlocks(ending) else { return nil }
        return PageSection(id: "last-start", title: "Last start", blocks: blocks)
    }
}
