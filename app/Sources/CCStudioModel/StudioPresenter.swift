import CCBoardView
import Foundation

/// What the presenters read the time, the numbers and the links by: the clock's reading, a
/// locale and a time zone, pinned in tests and the catalog, and the console the app opens
/// for what writes.
public struct StudioContext: Sendable {
    public var now: Date
    public var locale: Locale
    public var timeZone: TimeZone
    public var links: StudioLinks

    public init(now: Date, locale: Locale, timeZone: TimeZone, links: StudioLinks) {
        self.now = now
        self.locale = locale
        self.timeZone = timeZone
        self.links = links
    }
}

/// The Studio's words, one presenter per row kind. Each takes a board's view and the
/// context, and returns the row's text, what VoiceOver reads, and the place it opens.
public enum StudioPresenter {
    // MARK: - The window

    /// The whole window: the sidebar's boards, This Mac, the appearance, and the room of the
    /// board shown, or what the window says while no board is paired. In a world other than
    /// Rooms (CC-50), the world's screen takes the room's place; the switcher shows while there
    /// are two worlds or more.
    public static func screen(_ state: StudioState, appearance: Appearance, context: StudioContext) -> StudioScreen {
        screen(state, appearance: appearance, context: context, worlds: World.allCases)
    }

    /// The window with `worlds` in the switcher, and every world but those in `rooms` drawn from
    /// its ``WorldScreen``: the app's are this build's worlds, Rooms drawn one room at a time.
    /// Tests only pass others: a world drawn from its screen with no world drawn as rooms.
    static func screen(
        _ state: StudioState, appearance: Appearance, context: StudioContext, worlds: [World], rooms: Set<World> = [.rooms]
    ) -> StudioScreen {
        let shown = state.shown
        // CC-50: a world other than Rooms shows every board at once, in the room's place.
        let world = rooms.contains(state.world) ? nil : WorldPresenter.screen(state, context: context)
        let boards = state.boards.map { board in
            boardRow(
                board, view: state.views[board]?.view, isNotPaired: state.isNotPaired(board), isSelected: board == shown,
                questions: state.questions(on: board).count, context: context)
        }
        var shownRoom = world != nil ? nil : shown.map { board in
            Self.room(
                board, held: state.views[board], core: state.core, unheld: state.isUnheld(board), asked: state.asked.contains(board),
                rows: state.rows[board] ?? BoardView.ListRows(), context: context, exporting: state.exports[board],
                questions: QuestionPresenter.rows(state, board: board, context: context))
        }
        // CC-57: this Mac's sessions in the board's checkouts.
        if let board = shownRoom?.board { shownRoom?.sessions = SessionsPresenter.roomRow(board, state: state, context: context) }
        // The page over the room, if one is open: Back shows the page under it, or the room.
        var page = state.page.flatMap { place -> PageScreen? in
            guard let board = place.board else { return nil }
            // The Board page, which the board's lists draw (CC-31).
            if case .board = place {
                return BoardPagePresenter.screen(board, state: state, under: state.stack.dropLast().last ?? .room(board), context: context)
            }
            var around = PagePresenter.Around(
                under: state.stack.dropLast().last ?? .room(board), core: state.core, isNotPaired: state.isNotPaired(board),
                isUnheld: state.isUnheld(board), asked: state.asked.contains(board),
                decisions: state.decisions[board] ?? BoardDecisions(), signedIn: state.signedIn)
            around.admin = state.pageAdmin(board)
            around.sessions = state.pageSessions  // CC-60
            // The members and the machines, which the person's session reads (CC-41).
            if let admin = AdminPagePresenter.screen(place, state: state, around: around, context: context) { return admin }
            // This Mac's sessions, which the core learns on the Mac (CC-57).
            if let sessions = SessionsPresenter.screen(place, state: state, around: around, context: context) { return sessions }
            // A task's session on this Mac (CC-60).
            if let session = SessionPlacePresenter.screen(place, state: state, around: around, context: context) { return session }
            return PagePresenter.screen(place, read: state.read(place), around: around, context: context)
        }
        // The page a world opened goes back to the world, by its name (CC-50).
        if let world, state.stack.count == 1 { page?.back = WorldPresenter.back(to: world.world) }
        var card = Self.thisMac(state.core)
        card.sessions = SessionsPresenter.thisMacLine(state, context: context)  // CC-57
        return StudioScreen(
            boards: boards, room: shownRoom, page: page, empty: shown == nil ? emptyRoom : nil, thisMac: card,
            appearance: appearance, focusOnReturn: page == nil ? state.closedToRoom : nil, world: world,
            worlds: WorldPresenter.switcher(worlds, chosen: state.world))
    }

    /// The window while no board is paired.
    public static let emptyRoom = EmptyRoom(
        title: "No board is paired with this Mac",
        text: "Pair a board to see its tasks here: what is In Progress with its grant, and what waits on the board.",
        button: pairBoard)

    static let pairBoard = "Pair a board…"

    /// What the sidebar and the menu say of a board whose key stopped working.
    static let notPairedWords = "Not paired any more"

    // MARK: - The sidebar

    /// A paired board: 'tenant/repo', with 'N waiting' unless nothing waits. VoiceOver reads
    /// '<tenant>/<repo>, N waiting, M working'. `isNotPaired`: the board's key stopped working
    /// (``StudioState/isNotPaired(_:)``), and the row says so in place of its counts, as the
    /// menu does. `questions`: how many questions of the sessions the person started wait on
    /// the board (CC-67), which N counts as the menu does.
    public static func boardRow(
        _ board: BoardName, view: BoardView.Snapshot?, isNotPaired: Bool = false, isSelected: Bool, questions: Int = 0,
        context: StudioContext
    ) -> BoardRow {
        let name = board.description
        if isNotPaired {
            return BoardRow(
                board: board, text: name, waiting: nil, notPaired: notPairedWords, voiceOver: "\(name), not paired any more",
                isSelected: isSelected)
        }
        guard let view, let waits = Self.waiting(in: view).map({ $0 + questions }) else {
            return BoardRow(
                board: board, text: name, waiting: nil, notPaired: nil, voiceOver: "\(name), not read yet", isSelected: isSelected)
        }
        let working = view.counts?.inProgress ?? view.inProgress?.total ?? 0
        let waitingText = "\(number(waits, context)) waiting"
        return BoardRow(
            board: board, text: name, waiting: waits > 0 ? waitingText : nil, notPaired: nil,
            voiceOver: "\(name), \(waitingText), \(number(working, context)) working", isSelected: isSelected)
    }

    /// What waits on a board: its pending access requests and its tasks In Review. Nil until
    /// the board has been read.
    static func waiting(in view: BoardView.Snapshot) -> Int? {
        guard view.counts != nil || view.requests != nil || view.inReview != nil else { return nil }
        let requests = view.requests?.total ?? 0
        let review = view.counts?.inReview ?? view.inReview?.total ?? 0
        return requests + review
    }

    /// The This Mac card.
    public static func thisMac(_ core: StudioCore) -> ThisMacCard {
        let status: String
        var tone: StudioTone?
        switch core {
        case .running(let version):
            status = "Core running · cc-core \(version)"
        case .starting:
            status = "Starting the core…"
        case .stopped:
            status = "The core stopped"
            tone = .warning
        }
        return ThisMacCard(
            title: "This Mac", core: status, coreTone: tone,
            note: "This Mac's keys read, and send a decision only once you confirm it with Touch ID.", pair: pairBoard,
            notifications: NotificationsPresenter.open)
    }

    // MARK: - A room

    /// A board's room, from its last view. `unheld`: the core holds no key for the board, so
    /// nothing reads it. `asked`: a person asked to read it again, and the core has not
    /// answered with a read yet. A board whose key stopped working shows that line and none
    /// of its rows, whatever the core is doing, until a read with a key works, as the menu
    /// does: nothing read before counts. `rows`: how many rows of each list that grows the
    /// room asked the core for. `questions`: the questions of the sessions the person started
    /// on the board (CC-67), which its Waiting list counts and lists.
    public static func room(
        _ board: BoardName, held: StudioState.Held?, core: StudioCore, unheld: Bool = false, asked: Bool = false,
        rows: BoardView.ListRows = BoardView.ListRows(), context: StudioContext, exporting: BoardExportStatus? = nil,
        questions: [QuestionRow] = []
    ) -> Room {
        let notPaired = held?.isNotPaired == true && !unheld
        let view = notPaired ? held.map(rowless) : held?.view
        var loading: RoomLoading?
        if view?.lastOkAt == nil {
            let reading = core.isRunning && !unheld && [nil, .unchecked, .updating, .ok].contains(view?.status)
            loading = RoomLoading(
                text: reading ? "Reading \(board) for the first time…" : "Nothing has been read from \(board) yet.",
                isBusy: reading)
        }
        var room = Room(
            board: board, title: board.description, lastRead: lastRead(view, core: core, unheld: unheld, context: context),
            newTask: core.isRunning && !notPaired && !unheld ? newTask(board) : nil,
            notice: notice(board, held: held, core: core, unheld: unheld, asked: asked, context: context), loading: loading,
            counts: view.flatMap { counts($0, context: context) },
            inProgress: view.flatMap { inProgress($0, rows: rows.inProgress ?? StudioState.rowsAtFirst, context: context) },
            waiting: view.flatMap {
                waiting($0, rows: rows.inReview ?? StudioState.rowsAtFirst, questions: notPaired ? [] : questions, context: context)
            },
            zones: view.flatMap { zones($0, context: context) },
            plans: view.flatMap { plans($0, context: context) },
            audit: view.flatMap(auditLink), files: view.flatMap(filesLink),
            github: notPaired ? nil : view.flatMap { github($0) },
            export: export(board, status: exporting, core: core, held: !notPaired && !unheld))
        // The Board page's way in (CC-31).
        room.boardPage = BoardPagePresenter.roomLink(board, view: view, notPaired: notPaired, context: context)
        // The zones' owners and the board's settings (CC-34).
        room.owners = view.flatMap { owners($0, context: context) }
        room.settings = view.flatMap { settings($0) }
        return room
    }

    /// The room's last read: 'Updating…' while a read is under way, the first one included,
    /// else 'Updated 12 s ago' from the last read that worked, or 'Not read yet' when nothing
    /// reads the board: the core is not running or holds no key for it (`unheld`), or the
    /// board said why it cannot be read.
    public static func lastRead(_ view: BoardView.Snapshot?, core: StudioCore, unheld: Bool = false, context: StudioContext)
        -> String
    {
        if view?.status == .updating, core.isRunning { return "Updating…" }
        guard let read = view?.lastOkAt.flatMap(PairingPresenter.date) else {
            return core.isRunning && !unheld && [nil, .unchecked, .ok].contains(view?.status) ? "Updating…" : "Not read yet"
        }
        return "Updated \(ago(read, context: context))"
    }

    /// The counts of Triage, Todo, In Progress, In Review and Done. Canceled is not shown.
    public static func counts(_ view: BoardView.Snapshot, context: StudioContext) -> CountsRow? {
        guard let counts = view.counts else { return nil }
        let values = [
            ("Triage", counts.triage), ("Todo", counts.todo), ("In Progress", counts.inProgress),
            ("In Review", counts.inReview), ("Done", counts.done),
        ]
        let shown = values.map { CountsRow.Count(label: $0.0, value: number($0.1, context)) }
        let spoken = shown.map { "\($0.label) \($0.value)" }.joined(separator: ", ")
        return CountsRow(counts: shown, voiceOver: spoken)
    }

    /// The tasks In Progress, each with its plan chip and its grant, and 'Show 30 more' when
    /// the view left some out. `rows`: how many of them the room asked the core for.
    public static func inProgress(_ view: BoardView.Snapshot, rows: Int = StudioState.rowsAtFirst, context: StudioContext)
        -> TaskList?
    {
        guard let list = view.inProgress, let board = BoardName(view.board) else { return nil }
        let count = view.counts?.inProgress ?? list.total
        return TaskList(
            title: "In Progress", count: number(count, context),
            rows: list.rows.map { taskRow($0, board: board, context: context) },
            more: more(list.leftOut, of: .inProgress, board: board, rows: rows, context: context),
            empty: list.rows.isEmpty ? "No task is In Progress." : nil)
    }

    /// A task In Progress, with the console's card flags that apply (CC-72). VoiceOver reads
    /// '<id>, <title>, In Progress, <grant>' and each flag the grant does not say already.
    public static func taskRow(_ task: BoardView.InProgressTask, board: BoardName, context: StudioContext) -> TaskRow {
        let held = Self.grant(task.grant, now: context.now)
        let flags = TaskFlag.of(
            state: "In Progress", signals: task.signals ?? [], openPrs: task.openPrs, grantExpires: TaskFlag.expiry(of: task.grant),
            now: context.now)
        return TaskRow(
            id: task.id, title: task.title, plan: planChip(task), detail: held.text, detailTone: held.tone,
            voiceOver: ([task.id, task.title, "In Progress", held.text] + flags.spoken(context, besides: [held.text])).joined(separator: ", "),
            place: .task(board, task.id), flags: flags.chips(context))
    }

    /// The task's plan item, as the console shows it: 'P-1 #10'.
    public static func planChip(_ task: BoardView.InProgressTask) -> String? {
        guard let plan = task.planId, !plan.isEmpty else { return nil }
        guard let item = task.planItem, !item.isEmpty else { return plan }
        return "\(plan) #\(item)"
    }

    /// What waits on the board: its pending access requests, as one row, the `questions` of the
    /// sessions the person started (CC-67), and its tasks In Review, with 'Show 30 more' when
    /// the view left some out.
    public static func waiting(
        _ view: BoardView.Snapshot, rows: Int = StudioState.rowsAtFirst, questions: [QuestionRow] = [], context: StudioContext
    ) -> WaitingList? {
        guard let total = waiting(in: view).map({ $0 + questions.count }), let board = BoardName(view.board) else { return nil }
        let review = view.inReview
        let requests = requestsRow(view, context: context)
        let shown = (review?.rows ?? []).map { reviewRow($0, board: board, context: context) }
        return WaitingList(
            title: "Waiting", count: number(total, context), requests: requests, review: shown,
            more: more(review?.leftOut ?? 0, of: .inReview, board: board, rows: rows, context: context),
            empty: requests == nil && shown.isEmpty && questions.isEmpty
                ? "Nothing waits on the board: no access requests, and no task In Review." : nil,
            questions: questions, questionsNote: questions.isEmpty ? nil : QuestionPresenter.note)
    }

    /// The pending access requests, as one row: '2 access requests', which opens the board's
    /// requests page. Nil while there are none.
    public static func requestsRow(_ view: BoardView.Snapshot, context: StudioContext) -> LinkRow? {
        guard let requests = view.requests, let board = BoardName(view.board) else { return nil }
        return requestsRow(requests.total, board: board, context: context)
    }

    /// `total` pending access requests of the board, as one row: nil at none. A world says it of
    /// one task's requests (CC-50).
    static func requestsRow(_ total: Int, board: BoardName, context: StudioContext) -> LinkRow? {
        guard total > 0 else { return nil }
        let count = "\(number(total, context)) access \(total == 1 ? "request" : "requests")"
        return LinkRow(text: count, voiceOver: "\(count), waiting on a decision", place: .requests(board))
    }

    /// A task In Review, with when it was last updated. VoiceOver reads '<id>, <title>, In
    /// Review, Updated 2 h ago', as the row shows it.
    public static func reviewRow(_ task: BoardView.ReviewTask, board: BoardName, context: StudioContext) -> TaskRow {
        let updated = task.updatedAt.flatMap(PairingPresenter.date).map { "Updated \(ago($0, context: context))" }
        // CC-35: the signals of GET task-facts, after its state, as the console flags its card;
        // CC-72: with its open pull requests, every one of the console's flags that applies.
        let flags = TaskFlag.of(state: "In Review", signals: task.signals ?? [], openPrs: task.openPrs, grantExpires: nil, now: context.now)
        return TaskRow(
            id: task.id, title: task.title, plan: nil, detail: updated ?? "In Review", detailTone: nil,
            voiceOver: ([task.id, task.title, "In Review"] + flags.spoken(context) + [updated].compactMap { $0 }).joined(separator: ", "),
            place: .task(board, task.id), flags: flags.chips(context))
    }

    /// The zones, in one line: '4 zones · Zone map', or 'No zones agreed yet'. Both open the
    /// zones page.
    public static func zones(_ view: BoardView.Snapshot, context: StudioContext) -> LinkRow? {
        guard let zones = view.zones, let board = BoardName(view.board) else { return nil }
        guard zones.total > 0 else {
            return LinkRow(text: "No zones agreed yet", voiceOver: "No zones agreed yet. Zone map", place: .zones(board))
        }
        let count = "\(number(zones.total, context)) \(zones.total == 1 ? "zone" : "zones")"
        return LinkRow(text: "\(count) · Zone map", voiceOver: "\(count). Zone map", place: .zones(board))
    }

    /// The people who own the board's zones, in one line: '2 owners · Owners', 'Owners' when
    /// the view lists only some of the zones, or 'No owners yet'. Each opens the owners' page
    /// (CC-34). Nil until the board's zones are read.
    public static func owners(_ view: BoardView.Snapshot, context: StudioContext) -> LinkRow? {
        guard let zones = view.zones, let board = BoardName(view.board) else { return nil }
        guard zones.total > 0 else {
            return LinkRow(text: "No owners yet", voiceOver: "No owners yet. Owners", place: .owners(board))
        }
        guard zones.leftOut == 0 else { return LinkRow(text: "Owners", voiceOver: "Owners", place: .owners(board)) }
        let people = Set(zones.rows.map(\.owner)).count
        let count = "\(number(people, context)) \(people == 1 ? "owner" : "owners")"
        return LinkRow(text: "\(count) · Owners", voiceOver: "\(count). Owners", place: .owners(board))
    }

    /// The board's settings, in one line: the settings page (CC-34), which an owner signed in
    /// changes, and from which the members and the machines open (CC-41). Nil while the room
    /// shows none of the board's rows: nothing read yet, or its key stopped working.
    public static func settings(_ view: BoardView.Snapshot) -> LinkRow? {
        guard view.counts != nil, let board = BoardName(view.board) else { return nil }
        return LinkRow(
            text: "Settings · Members · Machines", voiceOver: "Settings, members and machines", place: .settings(board))
    }

    /// The plans, in one line: '2 plans · 1 active', or 'No plans yet'. Both open the plans page.
    public static func plans(_ view: BoardView.Snapshot, context: StudioContext) -> LinkRow? {
        guard let plans = view.plans, let board = BoardName(view.board) else { return nil }
        guard plans.total > 0 else {
            return LinkRow(text: "No plans yet", voiceOver: "No plans yet. Plans", place: .plans(board))
        }
        let count = "\(number(plans.total, context)) \(plans.total == 1 ? "plan" : "plans")"
        let active = plans.rows.filter { $0.state == .active }.count
        let text = active > 0 ? "\(count) · \(number(active, context)) active" : count
        return LinkRow(text: text, voiceOver: "\(text.replacingOccurrences(of: " · ", with: ", ")). Plans", place: .plans(board))
    }

    /// The row a capped list ends with: 'Show 30 more', which lists more of it in place, up
    /// to ``StudioState/rowsAtMost``; from there, how many it leaves out.
    public static func more(
        _ leftOut: Int, of list: BoardView.GrowingList, board: BoardName, rows: Int = StudioState.rowsAtFirst,
        context: StudioContext
    ) -> MoreRow? {
        guard leftOut > 0 else { return nil }
        let count = number(leftOut, context)
        let state = list == .inProgress ? "In Progress" : "In Review"
        guard rows < StudioState.rowsAtMost else {
            return MoreRow(
                text: "\(count) more not listed here", voiceOver: "\(count) more \(state), not listed here", board: board,
                list: list, canShowMore: false)
        }
        let next = number(min(StudioState.rowsAtFirst, leftOut), context)
        return MoreRow(
            text: "Show \(next) more", voiceOver: "Show \(next) more \(state), of \(count) not shown", board: board,
            list: list, canShowMore: true)
    }

    // MARK: - The line at the top of a room

    /// The room's one line, with at most one button: the core not running or started again,
    /// the core holding no key for the board (`unheld`), or the board's status when it is not
    /// read as it should be. A status says what happened (the core's own sentence when it
    /// sent one), that the rows are the last good read, and what to do now. Retry shows it is
    /// working while the board is read again, or asked to be (`asked`).
    public static func notice(
        _ board: BoardName, held: StudioState.Held?, core: StudioCore, unheld: Bool = false, asked: Bool = false,
        context: StudioContext
    ) -> Notice? {
        if held?.isNotPaired == true, !unheld {
            // The board stopped taking the key: this line, whatever the core is doing, until a
            // read with a key works.
            return notPairedNotice(board)
        }
        let view = held?.view
        let read = view?.lastOkAt.flatMap(PairingPresenter.date)
        let fromLastRead = read.map { "These rows are from the last read, \(ago($0, context: context))." }
        switch core {
        case .stopped:
            let restart = "Quit CC and open it again to start the core."
            guard let fromLastRead else {
                return Notice(tone: .warning, text: "The core stopped before it read \(board). \(restart)", button: nil)
            }
            return Notice(tone: .warning, text: "Not updating while the core is stopped. \(fromLastRead) \(restart)", button: nil)
        case .starting:
            guard let fromLastRead else { return nil }
            return Notice(tone: .warning, text: "Not updating while the core starts again. \(fromLastRead)", button: nil)
        case .running:
            break
        }
        if unheld {
            return Notice(
                tone: .warning, text: "CC's core has no key it can use for \(board), so nothing reads it. Pair it again to read it.",
                button: NoticeButton(label: "Pair again", action: .showPairing))
        }
        if held?.isStale == true, let read {
            return Notice(
                tone: .info,
                text: "From before the core started again: these rows are from the last read, \(ago(read, context: context)), and update at the board's next read.",
                button: nil)
        }
        guard let view else { return nil }
        let message = view.message.map(PairingPresenter.sentence).flatMap { $0.isEmpty ? nil : $0 }
        let last = read.map { "Showing the last good read, from \(ago($0, context: context))." } ?? "Nothing has been read from it yet."
        switch view.status {
        case .unchecked, .ok, .updating:
            return nil
        case .unreachable:
            return Notice(
                tone: .warning, text: "\(message ?? "\(board) did not answer.") \(last)",
                button: NoticeButton(label: "Retry", action: .readAgain(board), isBusy: held?.isReading == true || asked))
        case .notPaired:
            return notPairedNotice(board)
        case .paused:
            let when = view.until.flatMap(PairingPresenter.date).flatMap { until in
                until > context.now ? "at \(clockTime(until, context: context))" : nil
            }
            return Notice(
                tone: .info, text: "\(board) asked this Mac to slow down. CC reads it again \(when ?? "shortly").", button: nil)
        case .wrongBoard:
            return Notice(
                tone: .danger,
                text: "\(message ?? "\(board) is not a board at this address.") \(last) If the board was renamed, pair it again under its new name.",
                button: nil)
        case .tooOld:
            return Notice(
                tone: .warning,
                text: "\(message ?? "\(board) no longer speaks this app's protocol.") \(last) Install a newer CC to read it again.",
                button: nil)
        case .outsidePerimeter:
            return Notice(
                tone: .warning,
                text: "\(message ?? "Something stands between this Mac and \(board), such as a sign-in page.") \(last) CC keeps trying.",
                button: nil)
        case .rejected:
            return Notice(tone: .danger, text: "\(message ?? "\(board) refused this Mac's read.") \(last) CC keeps trying.", button: nil)
        }
    }

    /// The line of a board whose key stopped working, with Pair again.
    static func notPairedNotice(_ board: BoardName) -> Notice {
        Notice(
            tone: .danger, text: "This Mac's key no longer works on \(board): the board stopped accepting it. Pair it again to read it.",
            button: NoticeButton(label: "Pair again", action: .showPairing))
    }

    /// A not-paired board's view, as the room shows it: not paired, with the time of its last
    /// good read, and none of its rows. A new core reading it with the key the board refused
    /// is not shown as a read under way.
    static func rowless(_ held: StudioState.Held) -> BoardView.Snapshot {
        var view = held.view
        view.status = .notPaired
        view.message = nil
        view.until = nil
        view.counts = nil
        view.inProgress = nil
        view.inReview = nil
        view.todo = nil
        view.requests = nil
        view.zones = nil
        view.plans = nil
        return view
    }

    // MARK: - Times and numbers

    /// A grant's words, from the earliest of its expiry and its zones' against the clock:
    /// 'Grant expired' at or past it, then 'Grant · under a minute left', 'Grant · 12m
    /// left', 'Grant · 3h 12m left' and, from a day, 'Grant · 26h left'. Never 0 or a
    /// negative time.
    public static func grant(_ grant: BoardView.Grant, now: Date) -> (text: String, tone: StudioTone?) {
        switch grant {
        case .unread:
            return ("Grant not read yet", nil)
        case .noGrant:
            return ("No grant", nil)
        case .granted(let expires, let zones):
            let ends = ([expires] + zones.rows.map(\.expires)).compactMap { $0.flatMap(PairingPresenter.date) }
            guard let end = ends.min() else { return ("Grant · no expiry", nil) }
            guard let left = left(until: end, now: now) else { return ("Grant expired", .warning) }
            return ("Grant · \(left)", nil)
        }
    }

    /// The time left until `end`, as a grant words it: 'under a minute left', '12m left',
    /// '3h 12m left' and, from a day, '26h left'. Nil at or past it.
    public static func left(until end: Date, now: Date) -> String? {
        let seconds = end.timeIntervalSince(now)
        if seconds <= 0 { return nil }
        if seconds < 60 { return "under a minute left" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes)m left" }
        let hours = minutes / 60
        if hours < 24 {
            let rest = minutes % 60
            return rest == 0 ? "\(hours)h left" : "\(hours)h \(rest)m left"
        }
        return "\(hours)h left"
    }

    /// How long ago something happened: '12 s ago' under a minute, '4 min ago' under an
    /// hour, '3 h ago' under 48 hours and '2 days ago' from there, as the design system's
    /// relativeTime words it. Each unit is counted whole, never rounded up: 3 h 59 min is
    /// '3 h ago'. Never under a second. A no-break space keeps the number on the line of its
    /// unit.
    public static func ago(_ date: Date, context: StudioContext) -> String {
        let seconds = max(1, Int(context.now.timeIntervalSince(date)))
        if seconds < 60 { return "\(seconds)\(noBreak)s ago" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)\(noBreak)min ago" }
        let hours = minutes / 60
        if hours < 48 { return "\(number(hours, context))\(noBreak)h ago" }
        return "\(number(hours / 24, context))\(noBreak)days ago"
    }

    /// The space between a number and its unit, which a line never breaks at.
    public static let noBreak = "\u{00A0}"

    /// A time of day in the context's locale and time zone, with the day when it is not
    /// within the next day.
    static func clockTime(_ date: Date, context: StudioContext) -> String {
        let formatter = DateFormatter()
        formatter.locale = context.locale
        formatter.timeZone = context.timeZone
        formatter.dateStyle = date.timeIntervalSince(context.now) < 24 * 60 * 60 ? .none : .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// A count in the context's locale: 1,470 in English.
    static func number(_ value: Int, _ context: StudioContext) -> String {
        let formatter = NumberFormatter()
        formatter.locale = context.locale
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
