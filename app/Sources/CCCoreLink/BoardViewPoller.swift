import CCBoardView
import Foundation

/// Something that sends the core's methods and waits for their answers: a core, or the
/// supervisor that keeps one running.
public protocol CoreCalling: Sendable {
    func call<Method: CoreMethod>(
        _ method: Method.Type, _ params: Method.Params?, timeout: Duration
    ) async throws -> Method.Result
}

extension CoreProcess: CoreCalling {}
extension CoreSupervisor: CoreCalling {}

// MARK: - Typed calls

extension CoreCalling {
    /// Tells the core whether a window shows boards. While none does, the core reads none;
    /// `forward` says the window came forward, which reads each board not read in the
    /// last 20 seconds. Answers what the core now holds.
    @discardableResult
    public func readerVisible(_ visible: Bool, forward: Bool = false, timeout: Duration = .seconds(5)) async throws -> Bool {
        let params = ReaderVisible.Params(visible: visible, forward: forward ? true : nil)
        return try await call(ReaderVisible.self, params, timeout: timeout).visible
    }

    /// Tells the core whether it keeps boards current while no window shows them, as the
    /// menu needs. Answers what the core now holds.
    @discardableResult
    public func readerFollow(_ follow: Bool, timeout: Duration = .seconds(5)) async throws -> Bool {
        try await call(ReaderFollow.self, ReaderFollow.Params(follow: follow), timeout: timeout).follow
    }

    /// A board's view and its revision, or only the revision, with `unchanged`, when
    /// `revision` is the one the app holds. `rows`: how many tasks In Progress and In Review
    /// it lists, when the room asked for more than 30.
    public func boardView(
        _ board: String, holding revision: String? = nil, rows: BoardView.ListRows = BoardView.ListRows(),
        timeout: Duration = .seconds(5)
    ) async throws -> BoardView.Result {
        try await call(BoardView.self, BoardView.Params(board: board, revision: revision, rows: rows), timeout: timeout)
    }

    /// Opens a page of a board, and answers the core's name for it.
    public func openPage(_ place: PageView.Place, on board: String, timeout: Duration = .seconds(5)) async throws -> String {
        try await call(PageOpen.self, PageOpen.Params(board: board, place: place), timeout: timeout).page
    }

    /// A page and its revision, or only the revision, with `unchanged`, when `revision` is
    /// the one the app holds. A page the core no longer holds throws `unknown_page`.
    public func pageView(_ page: String, holding revision: String? = nil, timeout: Duration = .seconds(5)) async throws
        -> PageView.Result
    {
        try await call(PageView.self, PageView.Params(page: page, revision: revision), timeout: timeout)
    }

    /// A page with its list at the page `listPage`, from 0, and its revision (CC-72): its access
    /// requests, its zones, its plans, or a plan's phases and items; nil for the list's first.
    public func pageView(_ page: String, holding revision: String?, listPage: Int?, timeout: Duration = .seconds(5))
        async throws -> PageView.Result
    {
        try await call(PageView.self, PageView.Params(page: page, revision: revision, listPage: listPage), timeout: timeout)
    }

    /// Lets go of a page, and answers whether the core held it.
    @discardableResult
    public func closePage(_ page: String, timeout: Duration = .seconds(5)) async throws -> Bool {
        try await call(PageClose.self, PageClose.Params(page: page), timeout: timeout).closed
    }

    /// Asks the core to read a board now, and answers what it did.
    public func refreshBoard(_ board: String, timeout: Duration = .seconds(5)) async throws -> BoardRefresh.Outcome {
        try await call(BoardRefresh.self, BoardRefresh.Params(board: board), timeout: timeout).outcome
    }

    /// The state of every board the core holds, without keys.
    public func boardsStatus(timeout: Duration = .seconds(5)) async throws -> [BoardState] {
        try await call(BoardsStatus.self, nil, timeout: timeout).boards
    }
}

// MARK: - The poll

/// While a window shows boards, asks the core for each board's view every 2 seconds, and
/// publishes a board's view when its revision changes. While the app follows boards, for
/// its menu, it does the same with no window open, every 5 seconds: the core keeps the
/// views current from each board's events feed, and the window, the menu and anything else
/// read the one model this feeds.
///
/// Each round says first that the window is open, so that a core started again after a
/// crash learns it, then asks which boards the core holds, and each one's view with the
/// revision the poller holds: the core answers `unchanged` when that is still the
/// board's, and the poller publishes nothing for it. A round that fails, while the core
/// starts again for instance, publishes nothing, and the next one asks again.
///
/// Every `reader.visible` and `reader.follow` goes out one at a time, each once the one
/// before it was answered, in the order the window's events came: the core never ends up
/// reading for a window that closed, or not reading for one that is open. While following,
/// each round says `reader.follow` first, so that a core started again learns it too.
///
/// While the window shows pages, the poll holds them open in the core, the window's stack of
/// them, and each round asks for the page shown with the revision it holds, as it does for
/// a board's view; a page the stack lets go of is closed. The core forgets every page as the
/// window closes, and the poll opens again what the window shows when it opens.
///
/// While the window shows a board's lists, its Board page (CC-31), each round asks for them
/// too, with the filters chosen and the revision it holds, as it does for a page; and it asks
/// at once when the filters change.
///
/// A list shown a page at a time (CC-72), a column of the Board page or a page's list, is
/// asked for at the page the window turned it to, and at once when it turns: the core answers
/// from what it holds, and reads nothing more of the board for it.
///
/// The core is never asked to do anything else: the poll reads what the core holds,
/// and only the core reads the board.
public actor BoardViewPoller {
    public enum Change: Sendable, Equatable {
        /// A board's view, new or changed, with its revision.
        case view(BoardView.Snapshot, revision: String)
        /// A page, new or changed, with its revision.
        case page(PageView.Snapshot, revision: String)
        /// The core holds the board no more: it was unpaired.
        case removed(board: String)
        /// A board's lists, new or changed, with their revision (CC-31).
        case list(BoardList.Snapshot, revision: String)
    }

    /// A page the core holds open for the window: its name, and the revision of what the poll
    /// last published of it.
    private struct OpenPage {
        let page: String
        var revision: String?
    }

    /// Every change, in order. One reader: the app's model.
    public nonisolated let changes: AsyncStream<Change>
    /// The boards the core holds, as each round's `boards.status` names them: every round
    /// publishes them, and a reader that falls behind gets the newest only. One reader: the
    /// app's model, which tells a board it lists that nothing reads from one still to be read.
    public nonisolated let holdings: AsyncStream<[String]>

    private let publish: AsyncStream<Change>.Continuation
    private let publishHoldings: AsyncStream<[String]>.Continuation
    /// The core: internal for the lists an owner's administration reads (CC-41, AdminRead.swift).
    let core: any CoreCalling
    private let interval: Duration
    private let followInterval: Duration
    /// Whether a window that shows boards is open.
    private var windowOpen = false
    /// Whether the app follows boards with no window: ``follow(_:)``.
    private var following = false
    /// The revision of each board's last published view, kept while no window is open, so
    /// a board unpaired meanwhile is reported removed when one opens again.
    private var revisions: [String: String] = [:]
    /// The boards whose view the first rounds since a window opened publish again.
    private var republish: Set<String> = []
    /// The boards whose last published view says a read is under way.
    private var updating: Set<String> = []
    /// How many rounds have started.
    private var rounds = 0
    /// Each board's waits for its read to end, each with the rounds started when it began.
    private var readWaits: [String: [(after: Int, done: CheckedContinuation<Void, Never>)]] = [:]
    private var polling: Task<Void, Never>?
    /// The last `reader.visible` or `reader.follow` sent, which the next one waits for.
    private var visibleSent: Task<Bool, Never>?
    /// How many rows of each list each board's view lists, where the room asked for more
    /// than the core's first 30.
    private var rows: [String: BoardView.ListRows] = [:]
    /// The pages the window shows, the one on top last.
    private var shownPages: [PageAddress] = []
    /// The pages the core holds open for the window.
    private var openPages: [PageAddress: OpenPage] = [:]
    /// The last round of the pages, which the next one waits for: one at a time.
    private var pageWork: Task<Void, Never>?
    /// The pages the core would not open, by what it answered: an id no board can hold
    /// (`invalid_params`), or a board it holds no key for (`unknown_board`). Each is published
    /// once as the page's state, and not asked for again until the boards the core holds
    /// change, or the window opens again.
    private var refusedPages: [PageAddress: CoreError.Code] = [:]
    /// The boards the core held at the last round, in order.
    private var heldBoards: [String]?
    /// The lists the window shows, with the filters chosen: nil while no Board page is on top.
    private var shownList: BoardList.Address?
    /// The revision of the shown lists' last published answer.
    private var listRevision: String?
    /// The last round of the lists, which the next one waits for: one at a time.
    private var listWork: Task<Void, Never>?
    // CC-72
    /// The page each page's list is turned to, as the window says it: its access requests',
    /// its zones', its plans', or a plan's phases and items. A page not named shows its first.
    private var listPages: [PageAddress: Int] = [:]

    public init(core: any CoreCalling, interval: Duration = .seconds(2), followInterval: Duration = .seconds(5)) {
        self.core = core
        self.interval = interval
        self.followInterval = followInterval
        let (changes, publish) = AsyncStream.makeStream(of: Change.self)
        self.changes = changes
        self.publish = publish
        let (holdings, publishHoldings) = AsyncStream.makeStream(of: [String].self, bufferingPolicy: .bufferingNewest(1))
        self.holdings = holdings
        self.publishHoldings = publishHoldings
    }

    deinit {
        publish.finish()
        publishHoldings.finish()
    }

    /// A window that shows boards opened: the poll runs until ``windowClosed()``. Its first
    /// round publishes every board's view again, and reports removed the boards unpaired
    /// while no window was open.
    public func windowOpened() {
        guard !windowOpen else { return }
        windowOpen = true
        republish = Set(revisions.keys)
        // A poll that follows ends its round first, then the window's starts at once.
        let previous = polling
        previous?.cancel()
        polling = Task {
            await previous?.value
            await self.run()
        }
    }

    /// The app shows boards in its menu, or no more: while it does, the poll runs with no
    /// window open too, and the core follows each board's events feed. Off, with no window
    /// open, the poll stops and the core reads nothing.
    public func follow(_ on: Bool) async {
        guard on != following else { return }
        following = on
        guard !windowOpen else {
            // The window's rounds say it from the next; off is said now, so the core does not
            // follow once the window closes.
            if !on { _ = await send { try await $0.readerFollow(false) }.value }
            return
        }
        if on {
            if polling == nil { polling = Task { await self.run() } }
            return
        }
        guard let polling else { return }
        self.polling = nil
        polling.cancel()
        let stopped = send { try await $0.readerFollow(false) }
        await polling.value
        _ = await stopped.value
    }

    /// How many rows each of a board's two lists that grow lists: nil for the core's first 30.
    public func rows(_ rows: BoardView.ListRows, of board: String) {
        self.rows[board] = rows == BoardView.ListRows() ? nil : rows
    }

    /// The pages the window shows, the one on top last: the core holds each open, the poll
    /// reads the one on top at once and at each round after, and a page no longer shown is
    /// closed. Returns once the core has answered for the one on top.
    public func show(pages: [PageAddress]) async {
        guard pages != shownPages else { return }
        shownPages = pages
        guard windowOpen else { return }
        await pagesRound().value
    }

    /// The window came forward: the core reads each board it has not read in the last 20 seconds.
    public func windowCameForward() async {
        guard windowOpen else { return }
        _ = await sendVisible(true, forward: true).value
    }

    /// ⌘R or Retry: the core reads the board now, unless it did within 20 seconds.
    public func refresh(_ board: String) async throws -> BoardRefresh.Outcome {
        try await core.refreshBoard(board)
    }

    /// Returns once a round that starts after this call finds the board's read over: its
    /// view, changed or not, does not say updating. A read that ends as the last one did,
    /// an unreachable board's that fails again in a moment, leaves the view and its revision
    /// where they were, so nothing is published for it, and a round can miss the moment it
    /// said updating: this is then the only word that it ended. Returns at once while no
    /// window is open, and as the window closes or the core stops holding the board.
    public func readEnded(_ board: String) async {
        guard windowOpen else { return }
        let after = rounds
        await withCheckedContinuation { done in
            readWaits[board, default: []].append((after, done))
        }
    }

    /// The window closed: the poll stops, its last round done, and the core stops reading,
    /// unless the app follows boards: then the poll goes on at the pace of following.
    public func windowClosed() async {
        guard windowOpen else { return }
        windowOpen = false
        let polling = self.polling
        self.polling = nil
        polling?.cancel()
        // In line before the poll's round can send anything more: it sends nothing once cancelled.
        let closed = sendVisible(false)
        await polling?.value
        _ = await closed.value
        // The core let go of every page as it heard the window closed: they open again with it.
        await pageWork?.value
        openPages = [:]
        refusedPages = [:]
        // The window opens again on its lists as they are: the first round publishes them.
        await listWork?.value
        listRevision = nil
        for board in readWaits.keys { endReads(of: board, before: .max) }
        if following, !windowOpen, self.polling == nil { self.polling = Task { await self.run() } }
    }

    /// Ends the waits for a board's read that began before round `round` started.
    private func endReads(of board: String, before round: Int) {
        guard let waits = readWaits[board] else { return }
        for wait in waits where wait.after < round { wait.done.resume() }
        let left = waits.filter { $0.after >= round }
        readWaits[board] = left.isEmpty ? nil : left
    }

    /// Sends `reader.visible` once the one sent before it was answered, and answers whether
    /// the core took it.
    private func sendVisible(_ visible: Bool, forward: Bool = false) -> Task<Bool, Never> {
        send { try await $0.readerVisible(visible, forward: forward) }
    }

    /// Sends a call once the one sent before it was answered, and answers whether the core took it.
    private func send(_ call: @escaping @Sendable (any CoreCalling) async throws -> Void) -> Task<Bool, Never> {
        let previous = visibleSent
        let core = self.core
        let sent = Task<Bool, Never> {
            _ = await previous?.value
            do {
                try await call(core)
                return true
            } catch {
                return false
            }
        }
        visibleSent = sent
        return sent
    }

    private func run() async {
        while !Task.isCancelled {
            await round()
            try? await Task.sleep(for: windowOpen ? interval : followInterval)
        }
    }

    private func round() async {
        // Checked with nothing in between: once the window closed, no true follows its false.
        guard !Task.isCancelled else { return }
        if following {
            guard await send({ try await $0.readerFollow(true) }).value, !Task.isCancelled else { return }
        }
        if windowOpen {
            guard await sendVisible(true).value, !Task.isCancelled else { return }
        }
        rounds += 1
        let round = rounds
        do {
            let boards = try await core.boardsStatus().map(\.board)
            publishHoldings.yield(boards)
            // Another board, as a pairing brings: a page the core would not open is asked for again.
            let held = boards.sorted()
            if let before = heldBoards, before != held { refusedPages = [:] }
            heldBoards = held
            for board in boards {
                guard !Task.isCancelled else { return }
                let again = republish.contains(board)
                let answer = try await core.boardView(board, holding: again ? nil : revisions[board], rows: rows[board] ?? BoardView.ListRows())
                if let view = answer.view, again || answer.revision != revisions[board] {
                    revisions[board] = answer.revision
                    republish.remove(board)
                    if view.status == .updating { updating.insert(board) } else { updating.remove(board) }
                    publish.yield(.view(view, revision: answer.revision))
                }
                if !updating.contains(board) { endReads(of: board, before: round) }
            }
            for board in revisions.keys.sorted() where !boards.contains(board) {
                revisions[board] = nil
                republish.remove(board)
                updating.remove(board)
                publish.yield(.removed(board: board))
            }
            for board in readWaits.keys where !boards.contains(board) {
                endReads(of: board, before: .max)
            }
        } catch {
            // The next round asks again.
        }
        if windowOpen, !Task.isCancelled { await pagesRound().value }
        if windowOpen, !Task.isCancelled { await listRound().value }
    }

    // MARK: - The board's lists

    /// The board's lists the window shows, with the filters chosen, or nil once no Board page
    /// is on top: the poll asks for them at once and at each round after. Returns once the
    /// core has answered.
    public func show(list: BoardList.Address?) async {
        guard list != shownList else { return }
        shownList = list
        listRevision = nil
        guard windowOpen, list != nil else { return }
        await listRound().value
    }

    /// A round of the lists, after the one before it: one at a time.
    private func listRound() -> Task<Void, Never> {
        let previous = listWork
        let work = Task {
            await previous?.value
            await self.readList()
        }
        listWork = work
        return work
    }

    /// Asks for the lists shown with the revision held, and publishes them when it changed.
    /// An answer for lists no longer shown, as filters changed while it came, is dropped: the
    /// next round asks for the ones shown. A failure publishes nothing, and the next round
    /// asks again.
    private func readList() async {
        guard windowOpen, let address = shownList else { return }
        guard
            let answer = try? await core.boardList(
                address.board, filters: address.filters, pages: address.pages, holding: listRevision),
            shownList == address, windowOpen
        else { return }
        guard let list = answer.list, answer.revision != listRevision else { return }
        listRevision = answer.revision
        publish.yield(.list(list, revision: answer.revision))
    }

    // MARK: - Pages

    /// A round of the pages, after the one before it: one at a time, so that a page is
    /// opened once.
    private func pagesRound() -> Task<Void, Never> {
        let previous = pageWork
        let work = Task {
            await previous?.value
            await self.readPages()
        }
        pageWork = work
        return work
    }

    /// Closes the pages the window let go of, opens the one on top if the core does not hold
    /// it, and publishes it when its revision changed. A page the core no longer holds, as a
    /// core started again does not, is opened again; one the core answers for with another
    /// place, a new core's page of the same name, too.
    private func readPages() async {
        for (address, open) in openPages where !shownPages.contains(address) {
            openPages[address] = nil
            _ = try? await core.closePage(open.page)
        }
        guard windowOpen, let top = shownPages.last else { return }
        for _ in 0..<2 {
            guard windowOpen, shownPages.last == top, refusedPages[top] == nil else { return }
            let open: OpenPage
            do {
                open = try await opened(top)
            } catch CoreProcess.Failure.refused(let error) where Self.refusesForGood(error.code) {
                refusedPages[top] = error.code
                publish.yield(.page(Self.refusal(of: top, error), revision: Self.refusedRevision))
                return
            } catch {
                // The next round asks again.
                return
            }
            do {
                // CC-72: the page its list is turned to; an answer for another, as the list was
                // turned while it came, is dropped, and the round the turn started asks again.
                let listPage = listPages[top]
                let answer = try await core.pageView(open.page, holding: open.revision, listPage: listPage)
                guard listPages[top] == listPage else { return }
                guard let view = answer.view else { return }
                guard view.board == top.board, view.place == top.place else {
                    openPages[top] = nil
                    continue
                }
                guard openPages[top]?.page == open.page else { return }
                openPages[top]?.revision = answer.revision
                publish.yield(.page(view, revision: answer.revision))
                return
            } catch CoreProcess.Failure.refused(let error) where error.code == .unknownPage {
                openPages[top] = nil
            } catch {
                // The next round asks again.
                return
            }
        }
    }

    /// Whether the core's refusal to open a page holds until the boards it holds change:
    /// an id no board can hold, or a board it holds no key for. A refusal of the moment, a
    /// timeout or a spent budget, is asked again at the next round.
    static func refusesForGood(_ code: CoreError.Code) -> Bool {
        code == .invalidParams || code == .unknownBoard
    }

    /// The revision of a page the core would not open: no core's revision looks like it.
    static let refusedRevision = "refused"

    /// What the window shows of a page the core would not open, as the core says a page's
    /// state: a board it holds no key for is `not_paired`, in its words; an id no board can
    /// hold, a task or a plan the board does not have, `not_found`.
    static func refusal(of address: PageAddress, _ error: CoreError) -> PageView.Snapshot {
        let state: PageView.State = error.code == .unknownBoard ? .notPaired : .notFound
        return PageView.Snapshot(
            page: "", board: address.board, place: address.place, state: state,
            message: error.code == .unknownBoard ? error.message : nil)
    }

    // MARK: - A list a page at a time (CC-72)

    /// The page each page's list is turned to, as the window says it: its access requests',
    /// its zones', its plans', or a plan's phases and items; a page not named shows its first.
    /// A page whose list was turned is asked for again whole, at once when it is on top.
    public func show(listPages: [PageAddress: Int]) async {
        guard listPages != self.listPages else { return }
        let turned = Set(listPages.keys).union(self.listPages.keys).filter { listPages[$0] != self.listPages[$0] }
        self.listPages = listPages
        for address in turned { openPages[address]?.revision = nil }
        guard windowOpen, let top = shownPages.last, turned.contains(top) else { return }
        await pagesRound().value
    }

    // MARK: - More of a page (CC-33)

    /// Asks the core to read more of a page the window shows: a task's next older page of
    /// history, or with `.audits` a Done task's audit records; CC-73: or to show its newest
    /// events again, or the page of a list that holds row `from`. The page's next round shows
    /// the read under way, then what it brought: one starts at once. Nothing is asked of a
    /// page the core does not hold open for the window.
    public func more(_ address: PageAddress, part: PageMore.Part? = nil, from: Int? = nil) async {
        guard windowOpen, let open = openPages[address] else { return }
        _ = try? await core.morePage(open.page, part: part, from: from)
        await pagesRound().value
    }

    /// The core's page for an address, opened if it holds none for the window yet.
    private func opened(_ address: PageAddress) async throws -> OpenPage {
        if let open = openPages[address] { return open }
        let page = try await core.openPage(address.place, on: address.board)
        let open = OpenPage(page: page, revision: nil)
        if windowOpen, shownPages.contains(address) {
            openPages[address] = open
        } else {
            _ = try? await core.closePage(page)
        }
        return open
    }
}
