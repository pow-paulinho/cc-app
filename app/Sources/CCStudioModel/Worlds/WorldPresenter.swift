import CCBoardView
import Foundation

/// What a world shows, from the Studio's state (CC-50), as ``StudioPresenter`` makes the room.
/// Each board is its sidebar row and its room, made by ``StudioPresenter`` itself: every word,
/// VoiceOver label and place a world shows is the room's for the same row, so that the two
/// never say a thing two ways. A world lays the screen out and decides nothing.
public enum WorldPresenter {
    /// The whole world: every paired board in the sidebar's order, the board the person chose,
    /// and what waits on the person across every board.
    public static func screen(_ state: StudioState, context: StudioContext) -> WorldScreen {
        let boards = state.boards.map { board($0, state: state, context: context) }
        var screen = WorldScreen(
            world: state.world, boards: boards, focus: state.shown, waiting: waiting(boards, state: state, context: context),
            locale: context.locale)
        // CC-63: the sessions and the events the Terminal tables, in WorldSessions.swift.
        screen.sessions = sessions(state, context: context)
        screen.events = events(state, context: context)
        return screen
    }

    // MARK: - A board

    /// One board, as the sidebar and its room say it: the room as ``StudioPresenter`` makes it,
    /// which a world shows in its own way.
    public static func board(_ board: BoardName, state: StudioState, context: StudioContext) -> WorldBoard {
        let held = state.views[board]
        let notPaired = state.isNotPaired(board)
        // CC-67: the questions of the sessions the person started, which the sidebar counts and
        // the room lists, as the Studio gives them.
        let questions = QuestionPresenter.rows(state, board: board, context: context)
        let row = StudioPresenter.boardRow(
            board, view: held?.view, isNotPaired: notPaired, isSelected: board == state.shown, questions: questions.count,
            context: context)
        let room = StudioPresenter.room(
            board, held: held, core: state.core, unheld: state.isUnheld(board), asked: state.asked.contains(board),
            rows: state.rows[board] ?? BoardView.ListRows(), context: context, exporting: state.exports[board],
            questions: questions)
        // The view the room's rows come from: none of it once the board's key stopped working.
        let view = notPaired ? nil : held?.view
        return WorldBoard(
            board: board, row: row, read: read(room, notPaired: notPaired), lastRead: room.lastRead, counts: room.counts,
            boardPage: room.boardPage, waiting: room.waiting.map { waiting($0, view: view, board: board, context: context) },
            working: room.inProgress.map { working($0, view: view, board: board, context: context) })
    }

    /// Whether the board's last read worked: the room's line when it shows one, without its
    /// button, or else its loading line while nothing has been read of the board.
    static func read(_ room: Room, notPaired: Bool) -> WorldRead {
        if let notice = room.notice {
            let line = WorldNotice(tone: notice.tone, text: notice.text)
            return notPaired ? .notPaired(line) : .notice(line)
        }
        if let loading = room.loading { return .loading(loading) }
        return .current
    }

    /// What waits on the person on the board: the room's Waiting list, with each pending access
    /// request the view holds before the tasks In Review, the room's words for the tasks the view
    /// left out, and the room's row for each question (CC-67).
    static func waiting(_ list: WaitingList, view: BoardView.Snapshot?, board: BoardName, context: StudioContext) -> WorldList {
        let requests = (view?.requests?.rows ?? []).map { request($0, board: board, context: context) }
        let review = list.review.map { task($0, kind: .review, board: board) }
        let leftOut = view?.inReview?.leftOut ?? 0
        return WorldList(
            title: list.title, count: list.count, requests: list.requests, items: requests + review,
            more: more(leftOut, of: .inReview, board: board, context: context), empty: list.empty, leftOut: leftOut,
            questions: list.questions.map { question($0, board: board) })
    }

    /// What is working on the board: the room's In Progress list, each task with the room's row
    /// for the access requests of its that wait on the person.
    static func working(_ list: TaskList, view: BoardView.Snapshot?, board: BoardName, context: StudioContext) -> WorldList {
        let pending = view?.requests?.rows ?? []
        let items = list.rows.map { row in
            let asks = pending.filter { $0.taskId == row.id }.count
            return task(row, kind: .working, board: board, requests: StudioPresenter.requestsRow(asks, board: board, context: context))
        }
        let leftOut = view?.inProgress?.leftOut ?? 0
        return WorldList(
            title: list.title, count: list.count, requests: nil, items: items,
            more: more(leftOut, of: .inProgress, board: board, context: context), empty: list.empty, leftOut: leftOut)
    }

    /// A task's row in the room, as a world shows it: the row's words and place and, for a task
    /// In Progress, the room's row for its requests that wait, whose words VoiceOver reads after
    /// the task's.
    static func task(_ row: TaskRow, kind: WorldItem.Kind, board: BoardName, requests: LinkRow? = nil) -> WorldItem {
        WorldItem(
            key: WorldItem.Key(board: board, kind: kind, id: row.id), task: row.id, title: row.title, plan: row.plan,
            detail: row.detail, detailTone: row.detailTone, flags: row.flags, requests: requests,
            voiceOver: requests.map { "\(row.voiceOver), \($0.voiceOver)" } ?? row.voiceOver, place: row.place)
    }

    /// A pending access request, as a world shows it. The room counts the requests in one row;
    /// one at a time, the app words a request as the Island does, and it opens what the room's
    /// row opens: the board's access requests, where it waits on a decision.
    static func request(_ request: BoardView.AccessRequest, board: BoardName, context: StudioContext) -> WorldItem {
        let row = IslandPresenter.request(
            request, board: board, at: request.createdAt.flatMap(PairingPresenter.date), context: context)
        return WorldItem(
            key: WorldItem.Key(board: board, kind: .request, id: request.id), task: request.taskId, title: row.title, plan: nil,
            detail: row.detail, detailTone: nil, flags: [], requests: nil, voiceOver: row.voiceOver, place: row.place)
    }

    /// A question, as a world shows it (CC-67): the room's row for it, its words, VoiceOver's and
    /// its place, the session's; by its session's task, or the sessions page's 'No task'. Nothing
    /// in a world answers it: the person answers in the session's terminal.
    static func question(_ row: QuestionRow, board: BoardName) -> WorldItem {
        WorldItem(
            key: WorldItem.Key(board: board, kind: .question, id: row.id), task: row.task ?? SessionsPresenter.noTask,
            title: row.text, plan: nil, detail: row.detail, detailTone: nil, flags: [], requests: nil, voiceOver: row.voiceOver,
            place: row.place)
    }

    /// What a world says under a list the board's view cut short. The room lists more of it in
    /// place, which a world cannot: it says the room's words for the tasks it does not list,
    /// and opens the board's Board page, which lists them all.
    static func more(_ leftOut: Int, of list: BoardView.GrowingList, board: BoardName, context: StudioContext) -> LinkRow? {
        guard let more = StudioPresenter.more(leftOut, of: list, board: board, rows: StudioState.rowsAtMost, context: context) else {
            return nil
        }
        return LinkRow(text: more.text, voiceOver: "\(more.voiceOver). \(BoardPagePresenter.title)", place: .board(board))
    }

    // MARK: - Across every board

    /// What the summary of every board says while nothing waits on any board read.
    static let nothingWaiting = "Nothing waiting"
    /// What it says while no board has been read yet, as a room's last read says it.
    static let notReadYet = "Not read yet"

    /// What waits on the person across every board: the totals of every board the sidebar
    /// counts, a board not read yet and one whose key stopped working counting nothing, as in
    /// the sidebar, the menu and the Island; and the items each board shows of them. A board's
    /// questions (CC-67) count as the Island counts them, with its requests and tasks In Review:
    /// while the core runs, the board is paired and its key works.
    static func waiting(_ boards: [WorldBoard], state: StudioState, context: StudioContext) -> WorldWaiting {
        let several = boards.count > 1
        let items = boards.flatMap { board in
            (board.waiting?.items ?? []).map { several ? on(board.name, $0) : $0 }
        }
        let requests = items.filter { $0.kind == .request }
        let review = items.filter { $0.kind == .review }
        let questions = boards.flatMap { board in
            (board.waiting?.questions ?? []).map { several ? on(board.name, $0) : $0 }
        }
        guard !boards.isEmpty else {
            return WorldWaiting(count: nil, parts: nil, voiceOver: StudioPresenter.emptyRoom.title, requests: [], review: [])
        }
        typealias Counted = (requests: Int, review: Int, questions: Int)
        let counted = state.boards.filter { !state.isNotPaired($0) }.compactMap { board -> Counted? in
            guard let view = state.views[board]?.view, StudioPresenter.waiting(in: view) != nil else { return nil }
            return (view.requests?.total ?? 0, view.counts?.inReview ?? view.inReview?.total ?? 0, state.questions(on: board).count)
        }
        guard !counted.isEmpty else {
            return WorldWaiting(
                count: nil, parts: nil, voiceOver: notReadYet, requests: requests, review: review, questions: questions)
        }
        let asked = counted.map(\.requests).reduce(0, +)
        let inReview = counted.map(\.review).reduce(0, +)
        let asking = counted.map(\.questions).reduce(0, +)
        let total = asked + inReview + asking
        guard total > 0 else {
            return WorldWaiting(
                count: nil, parts: nil, voiceOver: nothingWaiting, requests: requests, review: review, questions: questions)
        }
        let count = "\(StudioPresenter.number(total, context)) waiting"
        let parts = MenuPresenter.parts(requests: asked, review: inReview, questions: asking, working: 0, context: context)
        return WorldWaiting(
            count: count, parts: parts, voiceOver: "\(count), \(parts.replacingOccurrences(of: " · ", with: ", "))",
            requests: requests, review: review, total: total, questions: questions)
    }

    /// An item in a list of every board's, which VoiceOver reads with its board, as Find reads
    /// a match on one of several boards: last, or, for a question (CC-67), before what its words
    /// end with, 'Answer in its terminal'.
    static func on(_ board: String, _ item: WorldItem) -> WorldItem {
        let answer = ". \(QuestionPresenter.answer)"
        let voiceOver =
            item.kind == .question && item.voiceOver.hasSuffix(answer)
            ? "\(item.voiceOver.dropLast(answer.count)), on \(board)\(answer)" : "\(item.voiceOver), on \(board)"
        return WorldItem(
            key: item.key, task: item.task, title: item.title, plan: item.plan, detail: item.detail, detailTone: item.detailTone,
            flags: item.flags, requests: item.requests, voiceOver: voiceOver, place: item.place)
    }

    // MARK: - The Studio's part

    /// The switcher: one choice for each of `worlds`, the one `chosen` selected. Nil while
    /// there are fewer than two.
    public static func switcher(_ worlds: [World], chosen: World) -> WorldSwitcher? {
        guard worlds.count >= 2 else { return nil }
        return WorldSwitcher(
            options: worlds.map { WorldSwitcher.Option(world: $0, name: $0.name, voiceOver: $0.voiceOver, isSelected: $0 == chosen) })
    }

    /// Back, on the page a world opened: to the world, by its name, as Back on a page over a
    /// room names its board.
    public static func back(to world: World) -> BackButton {
        BackButton(text: "Back", voiceOver: "Back to \(world.name)")
    }
}
