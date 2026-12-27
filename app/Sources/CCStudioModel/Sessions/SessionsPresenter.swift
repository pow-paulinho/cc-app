import CCBoardView
import CCSessions
import Foundation

/// The agent sessions page (CC-57): this Mac's Claude Code sessions in a board's checkouts, as
/// the core learned them on the Mac, first those with a task, then the Leads, apart, each marked
/// No task; and the board's checkout on this Mac and where claude and cycle are, each with
/// Choose…, an open panel. A session's row opens its task's page. Nothing on the page starts,
/// stops or types into a session, and no place of it is the console's: the sessions are the
/// Mac's, not a page of the board's. It says nothing of what a session may write: the app cannot
/// see whether a hook guards it. Since CC-65 it lists Codex's sessions beside Claude Code's, each
/// with its engine in the words a host's sessions have (CC-64), and holds the codex the app names
/// beside claude and cycle; a Codex session nothing reports says so: not reported.
public enum SessionsPresenter {
    /// The page's title, and the room's row's: 'Agent sessions'.
    public static let title = "Agent sessions"
    /// What every Choose… says.
    public static let choose = "Choose…"

    /// The page of a place, or nil for a place that is not this page.
    public static func screen(_ place: Place, state: StudioState, around: PagePresenter.Around, context: StudioContext) -> PageScreen? {
        guard case .sessions(let board) = place else { return nil }
        let header = PagePresenter.header(place, facts: nil)
        let view = around.core.isRunning ? state.sessions : nil
        var sections: [PageSection] = []
        var notice: Notice?
        var loading: RoomLoading?
        if !around.core.isRunning {
            notice = Notice(tone: .warning, text: "CC's core is not running, so this Mac's sessions are not read until it runs.", button: nil)
        } else if let view {
            sections += sessionSections(board, view: view, state: state, context: context)
            notice = herdrNotice(view.herdr)
        } else {
            loading = RoomLoading(text: "Reading this Mac's sessions…", isBusy: true)
        }
        // CC-64: each SSH host's sessions, as this Mac's, while the core runs.
        if around.core.isRunning { sections += hostSections(board, state: state, context: context) }
        sections.append(macSection(board, view: view, mac: state.mac))
        // CC-64: the hosts the person named, and the field that names another.
        sections.append(machinesSection(state: state, context: context))
        return PageScreen(
            place: place, back: PagePresenter.back(to: around.under), eyebrow: header.eyebrow, title: header.title,
            voiceOver: "\(header.eyebrow). \(header.title)", lastRead: nil, chips: [], notice: notice, loading: loading, empty: nil,
            sections: sections)
    }

    // MARK: - The room and This Mac

    /// The room's row: '2 sessions · Agent sessions' while some run in the board's checkouts, or
    /// 'Agent sessions'. Every board has it, read or not: its page holds the board's checkout.
    public static func roomRow(_ board: BoardName, state: StudioState, context: StudioContext) -> LinkRow {
        guard state.core.isRunning, state.sessions != nil else {
            return LinkRow(text: title, voiceOver: "\(title): this Mac's sessions in \(board)'s checkouts", place: .sessions(board))
        }
        let running = state.sessions(on: board).filter { $0.state != .ended }
        guard !running.isEmpty else {
            return LinkRow(text: title, voiceOver: "\(title): none on this Mac in \(board)'s checkouts now", place: .sessions(board))
        }
        let waiting = running.filter { $0.state == .waiting }.count
        let count = sessionsWords(running.count, context)
        let needs = waiting > 0 ? ", \(StudioPresenter.number(waiting, context)) \(waiting == 1 ? "needs" : "need") you" : ""
        return LinkRow(
            text: "\(count) · \(title)", voiceOver: "\(title): \(count) on this Mac in \(board)'s checkouts\(needs)",
            place: .sessions(board))
    }

    /// This Mac card's line: how many sessions run on this Mac, and how many terminals the app's
    /// herdr-core keeps running when the window closes. Nil while the core is not running or
    /// has not reported them. Once Codex's run (CC-65), it names the engines: '3 sessions: 2
    /// Claude Code, 1 Codex', or '1 Codex session'.
    public static func thisMacLine(_ state: StudioState, context: StudioContext) -> String? {
        guard state.core.isRunning, let view = state.sessions else { return nil }
        let running = view.sessions.rows.filter { $0.state != .ended }
        let codex = running.filter { $0.engine == .codex }.count
        let count: String
        if codex == 0 {
            count = sessionsWords(running.count, context)
        } else if codex == running.count {
            count = codex == 1 ? "1 Codex session" : "\(StudioPresenter.number(codex, context)) Codex sessions"
        } else {
            let claude = StudioPresenter.number(running.count - codex, context)
            count = "\(sessionsWords(running.count, context)): \(claude) Claude Code, \(StudioPresenter.number(codex, context)) Codex"
        }
        return "\(count.capitalizedFirst) · \(terminalsWords(view.herdr, context))"
    }

    /// '1 session', '3 sessions', 'no sessions'.
    static func sessionsWords(_ count: Int, _ context: StudioContext) -> String {
        switch count {
        case 0: "no sessions"
        case 1: "1 session"
        default: "\(StudioPresenter.number(count, context)) sessions"
        }
    }

    /// The terminals the app's herdr-core keeps, or why it keeps none.
    static func terminalsWords(_ herdr: SessionsView.Herdr, _ context: StudioContext) -> String {
        switch herdr.status {
        case .running:
            switch herdr.terminals {
            case nil: "herdr-core is listing its terminals"
            case 0?: "no terminals kept running"
            case 1?: "1 terminal kept running when you close the window"
            case let count?: "\(StudioPresenter.number(count, context)) terminals kept running when you close the window"
            }
        case .starting: "herdr-core is starting"
        case .missing, .failed: "herdr-core is not running"
        }
    }

    /// The page's line while the app's herdr-core does not run: its terminals are not counted.
    static func herdrNotice(_ herdr: SessionsView.Herdr) -> Notice? {
        guard herdr.status == .missing || herdr.status == .failed else { return nil }
        let why = herdr.message.map { " \($0)" } ?? ""
        return Notice(tone: .warning, text: "herdr-core is not running, so this Mac's terminals are not counted.\(why)", button: nil)
    }

    // MARK: - The sessions

    /// The sessions with a task first, then the Leads, apart; then where this Mac's other
    /// sessions are: on another board, or in no board's folder.
    static func sessionSections(_ board: BoardName, view: SessionsView.Snapshot, state: StudioState, context: StudioContext) -> [PageSection] {
        let mine = view.sessions.rows.filter { $0.board == board.description }
        let byId = Dictionary(view.sessions.rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let boardView = state.views[board]?.view
        let withTask = mine.filter { $0.task != nil }
        let leads = mine.filter { $0.task == nil }
        var sections: [PageSection] = []
        if withTask.isEmpty, leads.isEmpty {
            sections.append(
                PageSection(id: "sessions", title: "Sessions", count: "0", blocks: [.empty("No session on this Mac is in a checkout of \(board) now.")]))
        }
        if !withTask.isEmpty {
            sections.append(
                PageSection(
                    id: "with-a-task", title: "With a task", count: StudioPresenter.number(withTask.count, context),
                    blocks: [.rows(withTask.map { row($0, board: board, boardView: boardView, sessions: byId, context: context) })]))
        }
        if !leads.isEmpty {
            sections.append(
                PageSection(
                    id: "leads", title: "Leads", count: StudioPresenter.number(leads.count, context),
                    blocks: [.rows(leads.map { row($0, board: board, boardView: boardView, sessions: byId, context: context) })]))
        }
        if let elsewhere = elsewhere(board, view: view, state: state, context: context) { sections.append(elsewhere) }
        if view.sessions.leftOut > 0 {
            let left = view.sessions.leftOut
            let more =
                left == 1
                ? "1 more session on this Mac is not listed here"
                : "\(StudioPresenter.number(left, context)) more sessions on this Mac are not listed here"
            if let last = sections.popLast() {
                sections.append(PageSection(id: last.id, title: last.title, count: last.count, chip: last.chip, blocks: last.blocks + [.more(more)]))
            }
        }
        return sections
    }

    /// A session's row: who it is and what it runs, its task and the task's state on the board,
    /// its own state and since when, the grant's time left, and who started it. A session with
    /// a task opens the task's page, and one started through CC its session's (CC-60); a Lead's
    /// row only reads, marked No task.
    static func row(
        _ session: SessionsView.Session, board: BoardName, boardView: BoardView.Snapshot?, sessions: [String: SessionsView.Session],
        context: StudioContext
    ) -> PageRow {
        let agent = agentName(session)
        let engine = engineName(session.engine)
        var lines: [String] = []
        if let task = session.task {
            lines.append(([task] + [boardState(task, in: boardView)].compactMap { $0 } + [engine]).joined(separator: " · "))
        } else {
            lines.append("\(session.branch.map { "On \($0)" } ?? "On no branch") · \(engine)")
        }
        lines.append(stateWords(session, context: context))
        if let task = session.task, let grant = boardView?.inProgress?.rows.first(where: { $0.id == task })?.grant {
            lines.append(StudioPresenter.grant(grant, now: context.now).text)
        }
        var voiceOverMore = ""
        switch session.startedBy {
        case .lead:
            lines.append(startedByLead)
            if let lead = session.lead.flatMap({ sessions[$0] }) { voiceOverMore = ". Its Lead: \(agentName(lead))" }
        case .cc:
            lines.append("Started through CC")
        case .you:
            break
        }
        let chip = stateChip(session.state)
        let tag = session.task == nil ? Chip(text: noTask, tone: .neutral) : nil
        // VoiceOver reads the lines as sentences, with commas for the dots between their parts.
        let heard = ([agent, chip.text] + [tag?.text].compactMap { $0 }).joined(separator: ", ")
        let said = lines.map { $0.replacingOccurrences(of: " · ", with: ", ") }.joined(separator: ". ")
        var row = PageRow(
            id: session.id, title: agent, lines: lines, code: [session.cwd], chip: chip,
            voiceOver: "\(heard). \(said)\(voiceOverMore). In \(session.cwd)",
            place: session.task.map { session.startedBy == .cc ? .session(board, $0) : .task(board, $0) })
        row.tag = tag
        return row
    }

    /// What a session started by a Lead says, as the task names it.
    public static let startedByLead = "Started by Lead, not by you"
    /// What a Lead's row is marked: a session on a branch that binds no task.
    public static let noTask = "No task"

    /// A session's name, as Claude Code's list gives one, or its folder's.
    static func agentName(_ session: SessionsView.Session) -> String {
        if let name = session.name, !name.isEmpty { return name }
        let folder = URL(fileURLWithPath: session.cwd).lastPathComponent
        return folder.isEmpty || folder == "/" ? session.cwd : folder
    }

    /// The engine's name, on this Mac and on a host alike (CC-64, CC-65): 'Claude Code', 'Codex'.
    static func engineName(_ engine: SessionsView.Engine) -> String {
        switch engine {
        case .claude: "Claude Code"
        case .codex: "Codex"
        }
    }

    /// The engine's program, as the core runs it and the sessions page names it: 'claude', 'codex'.
    static func programName(_ engine: SessionsView.Engine) -> String {
        switch engine {
        case .claude: MacProgram.claude.fileName
        case .codex: MacProgram.codex.fileName
        }
    }

    /// The task's state on the board, from the lists of its view the Mac holds: nil when they
    /// do not hold it.
    static func boardState(_ task: String, in view: BoardView.Snapshot?) -> String? {
        guard let view else { return nil }
        if view.inProgress?.rows.contains(where: { $0.id == task }) == true { return "In Progress" }
        if view.inReview?.rows.contains(where: { $0.id == task }) == true { return "In Review" }
        if view.todo?.rows.contains(where: { $0.id == task }) == true { return "Todo" }
        return nil
    }

    /// The session's state and since when: 'Working for 4 min', 'Waiting 2 min for your
    /// permission', 'Turn ended 12 min ago'; for a Codex session nothing reports (CC-65), that it
    /// runs and that its state is not reported.
    static func stateWords(_ session: SessionsView.Session, context: StudioContext) -> String {
        let since = PairingPresenter.date(session.since)
        let lasted = since.map { " for \(Self.lasted($0, context: context))" } ?? ""
        let ago = since.map { " \(StudioPresenter.ago($0, context: context))" } ?? ""
        switch session.state {
        case .started: return "Started\(ago)"
        case .working: return "Working\(lasted)"
        case .waiting:
            let waited = since.map { " \(Self.lasted($0, context: context))" } ?? ""
            return "Waiting\(waited) \(waitWords(session.waitingFor))"
        case .turnEnded: return "Turn ended\(ago)"
        case .ended: return "Ended\(ago)"
        case .notReported: return notReported
        }
    }

    /// What a Codex session the app did not start says of its state (CC-65): Codex reports it only
    /// in a terminal of CC's, and its notify only to the cc-hook a start of CC's gives it.
    public static let notReported = "Running: its state is not reported, as CC did not start it"

    static func waitWords(_ wait: SessionsView.Wait?) -> String {
        switch wait {
        case .permission: "for your permission"
        case .question: "for your answer"
        case .plan: "for you to approve its plan"
        case .form: "for you to fill in a form"
        // CC-65: Codex's, as herdr-core's terminal reports it.
        case .auth: "for you to sign in"
        case nil: "for you"
        }
    }

    static func stateChip(_ state: SessionsView.State) -> Chip {
        switch state {
        case .started: Chip(text: "Started", tone: .info)
        case .working: Chip(text: "Working", tone: .primary)
        case .waiting: Chip(text: "Needs you", tone: .warning)
        case .turnEnded: Chip(text: "Idle", tone: .neutral)
        case .ended: Chip(text: "Ended", tone: .neutral)
        case .notReported: Chip(text: "Not reported", tone: .neutral)
        }
    }

    /// How long a state has lasted, in the units of ``StudioPresenter/ago(_:context:)``, each
    /// counted whole: '12 s', '4 min', '3 h', '2 days'.
    static func lasted(_ since: Date, context: StudioContext) -> String {
        let noBreak = StudioPresenter.noBreak
        let seconds = max(1, Int(context.now.timeIntervalSince(since)))
        if seconds < 60 { return "\(seconds)\(noBreak)s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)\(noBreak)min" }
        let hours = minutes / 60
        if hours < 48 { return "\(StudioPresenter.number(hours, context))\(noBreak)h" }
        return "\(StudioPresenter.number(hours / 24, context))\(noBreak)days"
    }

    /// This Mac's other sessions that have not ended, counted as the room and This Mac count
    /// them: on another board, whose page lists them, or in no board's folder, which no board's
    /// page lists. Nil when there are none.
    static func elsewhere(_ board: BoardName, view: SessionsView.Snapshot, state: StudioState, context: StudioContext) -> PageSection? {
        var rows: [PageRow] = []
        let running = view.sessions.rows.filter { $0.state != .ended }
        let others = Dictionary(grouping: running.filter { $0.board != nil && $0.board != board.description }) { $0.board ?? "" }
        for name in others.keys.sorted() {
            let count = sessionsWords(others[name]?.count ?? 0, context)
            if let other = BoardName(name), state.paired.contains(other) {
                rows.append(
                    PageRow(
                        id: "board \(name)", title: name, lines: [count.capitalizedFirst], voiceOver: "\(name): \(count) in its checkouts",
                        place: .sessions(other)))
            } else {
                rows.append(
                    PageRow(
                        id: "board \(name)", title: name, lines: ["\(count.capitalizedFirst) · not paired with this Mac"],
                        voiceOver: "\(name), which is not paired with this Mac: \(count) in its checkouts"))
            }
        }
        let nowhere = running.filter { $0.board == nil }
        if !nowhere.isEmpty {
            let count = sessionsWords(nowhere.count, context)
            let folders = Array(Set(nowhere.map(\.cwd))).sorted()
            rows.append(
                PageRow(
                    id: "no board", title: "In no board's folder", lines: [count.capitalizedFirst], code: folders,
                    voiceOver: "In no board's folder: \(count), in \(folders.joined(separator: ", "))"))
        }
        guard !rows.isEmpty else { return nil }
        return PageSection(id: "elsewhere", title: "Elsewhere on this Mac", blocks: [.rows(rows)])
    }

    // MARK: - This Mac: the checkout, claude, codex and cycle

    /// What the core reads the sessions from, and the board's checkout on this Mac, claude, codex
    /// (CC-65) and cycle, each with Choose….
    static func macSection(_ board: BoardName, view: SessionsView.Snapshot?, mac: MacSetup) -> PageSection {
        var blocks: [PageBlock] = []
        if let view {
            blocks.append(
                .facts([
                    PageFact(label: "Terminals", value: terminalsFact(view.herdr)),
                    PageFact(label: "Hooks", value: hooksFact(view.hooks)),
                    PageFact(label: "Claude Code's list", value: agentsFact(view.agents, claude: mac.claude)),
                ]))
        }
        blocks.append(.rows([checkoutRow(board, mac: mac)] + MacProgram.allCases.map { programRow($0, mac: mac) }))
        return PageSection(id: "this-mac", title: "On this Mac", blocks: blocks)
    }

    static func terminalsFact(_ herdr: SessionsView.Herdr) -> String {
        switch herdr.status {
        case .running:
            switch herdr.terminals {
            case nil: return "herdr-core runs, and is listing its terminals"
            case 0?: return "herdr-core runs, and keeps no terminal running"
            case 1?: return "herdr-core keeps 1 terminal running, also when you close the window"
            case let count?: return "herdr-core keeps \(count) terminals running, also when you close the window"
            }
        case .starting: return "herdr-core is starting"
        case .missing, .failed: return "herdr-core is not running\(herdr.message.map { ": \($0)" } ?? "")"
        }
    }

    static func hooksFact(_ hooks: SessionsView.Hooks) -> String {
        switch hooks.status {
        case .listening: "Listening for the sessions whose hooks tell CC of them"
        case .failed: "Not listening\(hooks.message.map { ": \($0)" } ?? "")"
        }
    }

    static func agentsFact(_ agents: SessionsView.Agents, claude: String?) -> String {
        switch agents.status {
        case .polling: "Read every 30 s with \(claude ?? "the claude CC names")"
        case .off: "Not read: CC names no claude. Choose it below."
        case .failed: "Not read\(agents.message.map { ": \($0)" } ?? "")"
        }
    }

    /// Checkout on this Mac: the folder the core accepted, the one it is checking, or why it
    /// refused the last one chosen; and Choose…. `title`: the row's, which its VoiceOver starts
    /// with; the onboarding's repositories name the board there (CC-68).
    static func checkoutRow(_ board: BoardName, mac: MacSetup, title: String = "Checkout on this Mac") -> PageRow {
        let choice = MacChoice.checkout(board)
        let kept = mac.checkouts[board]
        var lines: [String] = []
        var chip: Chip?
        if let checking = mac.checking[choice] {
            lines.append("Checking \(checking)…")
            chip = Chip(text: "Checking", tone: .info)
        } else if let refusal = mac.refusals[choice] {
            lines.append("Not taken: \(refusalWords(refusal))")
            chip = Chip(text: "Refused", tone: .danger)
        }
        if kept == nil, lines.isEmpty { lines.append("Not chosen yet: the top folder of a checkout of \(board) on this Mac.") }
        var row = PageRow(
            id: "checkout", title: title, lines: lines, code: kept.map { [$0] } ?? [], chip: chip,
            voiceOver: "\(title): \(([kept ?? "not chosen yet"] + lines.filter { !$0.hasPrefix("Not chosen yet") }).joined(separator: ". "))")
        row.actions = [ActionButton(text: choose, voiceOver: "Choose the checkout of \(board) on this Mac", action: .choose(choice))]
        return row
    }

    /// claude, codex or cycle: where it is, found in a usual install place or chosen, or where it
    /// was looked for; why the last file chosen was refused; and Choose…. `saysWithout`: whether a
    /// program not found says what CC does without it; the onboarding's tools say it in words of
    /// their own (CC-68).
    static func programRow(_ program: MacProgram, mac: MacSetup, saysWithout: Bool = true) -> PageRow {
        let choice = MacChoice.program(program)
        let place = mac.programs[program]
        var lines: [String] = []
        var chip: Chip?
        switch place {
        case .found?: lines.append("Found in a usual install place")
        case .chosen?: lines.append("Chosen by you")
        case .notFound(let searched)?:
            lines.append(searched.isEmpty ? "Not found" : "Not in \(listed(searched, or: true))")
            // CC-65: Codex's sessions are listed without claude: what it costs is Claude Code's.
            if program == .claude, saysWithout { lines.append("Without it, CC lists only the Claude Code sessions whose hooks tell it of them.") }
            // CC-65: Codex's sessions are listed all the same; a start needs claude or codex.
            if program == .codex, saysWithout { lines.append("Without it, CC starts no Codex session, and still lists those that run.") }
            chip = Chip(text: "Not found", tone: program == .claude ? .warning : .neutral)
        case nil: lines.append("Not looked for yet")
        }
        if let refusal = mac.refusals[choice] {
            lines.append("Not taken: \(refusalWords(refusal))")
            chip = Chip(text: "Refused", tone: .danger)
        }
        let path = place?.path
        var row = PageRow(
            id: program.rawValue, title: program.fileName, lines: lines, code: path.map { [$0] } ?? [], chip: chip,
            voiceOver: "\(program.fileName): \(([path].compactMap { $0 } + lines).joined(separator: ". "))")
        let voiceOver =
            switch program {
            case .claude: "Choose the claude CC names to the core"
            case .codex: "Choose the codex CC starts Codex sessions with"
            case .cycle: "Choose the cycle CC names"
            }
        row.actions = [ActionButton(text: choose, voiceOver: voiceOver, action: .choose(choice))]
        return row
    }

    // MARK: - The open panel

    /// What the open panel of a choice says and offers: a folder for a checkout, a file for a
    /// program, in the folder of what was kept before.
    public struct Panel: Equatable, Sendable {
        public let title: String
        public let message: String
        public let prompt: String
        /// A folder is chosen, not a file.
        public let choosesFolder: Bool
        /// Hidden folders show: ~/.local/bin and ~/.claude/local are, where claude is installed.
        public let showsHidden: Bool
        /// The folder the panel opens in, when one was kept before.
        public let opensIn: String?
    }

    /// The open panel of a choice.
    public static func panel(_ choice: MacChoice, mac: MacSetup) -> Panel {
        switch choice {
        case .checkout(let board):
            let kept = mac.checkouts[board].map { URL(fileURLWithPath: $0).deletingLastPathComponent().path }
            return Panel(
                title: "Checkout on this Mac",
                message: "Choose the top folder of a checkout of \(board) on this Mac: the folder whose .zones/board.json names \(board).",
                prompt: "Choose", choosesFolder: true, showsHidden: false, opensIn: kept)
        case .program(let program):
            let kept = mac.programs[program]?.path.map { URL(fileURLWithPath: $0).deletingLastPathComponent().path }
            let what =
                switch program {
                case .claude: "Claude Code's claude"
                case .codex: "Codex's codex"
                case .cycle: "CC's cycle"
                }
            return Panel(
                title: program.fileName,
                message: "Choose \(what), the program named \(program.fileName). CC looks at the file, and does not run it.",
                prompt: "Choose", choosesFolder: false, showsHidden: true, opensIn: kept)
        }
    }

    // MARK: - Refusals

    /// Why a choice was not taken, in words.
    public static func refusalWords(_ refusal: ChoiceRefusal) -> String {
        switch refusal {
        case .checkout(let answer):
            return checkoutWords(answer)
        case .program(let program, let path, let fault):
            switch fault {
            case .notThere: return "Nothing is at \(path)."
            case .notAFile: return "\(path) is not a file. Choose the \(program.fileName) program itself."
            case .notRunnable: return "\(path) is not a program this Mac user can run."
            case .otherName: return "\(path) is not named \(program.fileName). Choose the program named \(program.fileName)."
            }
        case .unchecked(let path, let trouble):
            return "CC could not check \(path): \(trouble)"
        }
    }

    /// The core's answer to `checkout.check`, in words: why the folder is not the board's checkout.
    static func checkoutWords(_ answer: CheckoutCheck.Result) -> String {
        let board = answer.board
        let path = answer.path
        switch answer.status {
        case .ok:
            return "\(answer.checkout ?? path) is a checkout of \(board)."
        case .failed:
            return "CC could not check \(path): \(answer.message ?? "git could not say.")"
        case .refused:
            switch answer.reason {
            case .notAFolder?:
                return "\(path) is not a folder. Choose the top folder of a checkout of \(board)."
            case .notACheckout?:
                return "\(path) is not a git checkout. Choose the top folder of a checkout of \(board)."
            case .notTopLevel?:
                guard let top = answer.top else { return "\(path) is inside a checkout, not its top folder." }
                return "\(path) is inside the checkout \(top), not its top folder. Choose \(top)."
            case .noBoard?:
                return "\(path) names no board: it has no .zones/board.json CC can read."
            case .otherBoard?:
                return "\(path) is a checkout of \(answer.names ?? "another board"), not of \(board): its .zones/board.json names \(answer.names ?? "another board")."
            case nil:
                return "\(path) is not a checkout of \(board)."
            }
        }
    }

    /// 'a, b or c'; 'a, b and c' with `or` false.
    static func listed(_ items: [String], or: Bool) -> String {
        guard items.count > 1, let last = items.last else { return items.first ?? "" }
        return "\(items.dropLast().joined(separator: ", ")) \(or ? "or" : "and") \(last)"
    }
}

extension String {
    /// The text with its first letter a capital: 'No sessions'.
    fileprivate var capitalizedFirst: String {
        prefix(1).uppercased() + dropFirst()
    }
}
