import CCBoardView
import CCSessions
import Foundation

/// The core, as the Studio shows it.
public enum StudioCore: Equatable, Sendable {
    /// Starting: at launch, or again after it stopped.
    case starting
    /// Answering, with its version from hello.
    case running(version: String)
    /// Stopped, and not started again.
    case stopped

    /// Whether a core answers.
    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

/// What the Studio holds: the boards paired with this Mac, the last view the core gave of
/// each, the core's state and the board shown. It reads nothing itself: the app hands it
/// the Keychain's boards, the board reader's views and the supervisor's states.
public struct StudioState: Equatable, Sendable {
    /// A board's last view.
    public struct Held: Equatable, Sendable {
        public var view: BoardView.Snapshot
        /// The rows are a core's that stopped: they stay until the new core's first read
        /// replaces them.
        public var isStale: Bool
        /// The core is reading the board again, and the view keeps the status of the read
        /// before, a failure, until this read settles.
        public var isReading: Bool
        /// The board stopped taking this Mac's key, and the core has read it with no other key
        /// since. Nothing read of it before counts, in the menu or the window. Nil takes it from
        /// the view.
        public var isNotPaired: Bool
        /// The core that said the key stopped working has stopped since. The one running was
        /// handed the Keychain's key as it started, perhaps the one refused: its first views
        /// know nothing of it, so only a read that works ends it, or a key a pairing again
        /// stores. While the core that said it runs, anything else it says of the board ends
        /// it, as it reads a board that refused its key again only with a new one.
        public var isNotPairedFromBefore: Bool

        public init(
            view: BoardView.Snapshot, isStale: Bool = false, isReading: Bool = false, isNotPaired: Bool? = nil,
            isNotPairedFromBefore: Bool = false
        ) {
            self.view = view
            self.isStale = isStale
            self.isReading = isReading
            self.isNotPaired = isNotPaired ?? (view.status == .notPaired)
            self.isNotPairedFromBefore = isNotPairedFromBefore
        }
    }

    /// The boards the Keychain holds a key for.
    public private(set) var paired: [BoardName]
    /// The last view of each board the reader has given one of.
    public private(set) var views: [BoardName: Held]
    public private(set) var core: StudioCore
    /// The board a person chose, if they chose one.
    public private(set) var selected: BoardName?
    /// The boards the core holds a key for, as the board reader or the last hand-over said:
    /// nil until one has.
    public private(set) var coreHolds: Set<BoardName>?
    /// Boards listed since the core was last handed the boards: none is called unheld until
    /// a hand-over is over, however long the boards.set waits, on a Keychain prompt say.
    private var handing: Set<BoardName> = []
    /// The boards a person asked to read again, until the read the core started is over, or
    /// the core answered that it started none.
    public private(set) var asked: Set<BoardName> = []
    /// How many times a core has answered: from the second, a core started again.
    private var coreRuns = 0
    /// How many rows each of a board's two lists that grow asks the core for, once a person
    /// asked for more of it than the view's first ``StudioState/rowsAtFirst``: each list on
    /// its own.
    public private(set) var rows: [BoardName: BoardView.ListRows] = [:]

    /// The pages a person opened over the shown board's room, the one shown last: each a
    /// place inside the app on that board. Empty while the room shows. A room, a board
    /// pressed in the sidebar, or a page of another board starts it again.
    public private(set) var stack: [Place] = []
    /// What the core last read of each page in the stack: held in memory only while the page
    /// is in the stack, and never written anywhere.
    public private(set) var pages: [PageAddress: PageView.Snapshot] = [:]
    /// The page Back closed last to show the room again: the room's row that opened it
    /// takes focus back. Nil once anything else is opened or pressed.
    public private(set) var closedToRoom: Place?
    /// What each board said of the decisions sent from this Mac (CC-29), in memory only, for
    /// as long as the app runs and the board stays paired with the same key.
    public private(set) var decisions: [BoardName: BoardDecisions] = [:]

    // The board's lists (CC-31).

    /// The filters a person chose on each board's Board page, kept while the board is paired
    /// and the app runs: in memory only, and never written anywhere.
    public private(set) var boardFilters: [BoardName: BoardList.Filters] = [:]
    /// What the core last answered of each board's lists: held only while the stack holds the
    /// board's Board page, and never written anywhere.
    public private(set) var lists: [BoardName: BoardList.Snapshot] = [:]
    // CC-72: the lists a page at a time (StudioStateLists.swift).
    /// The page each column of a board's Board page is turned to: kept while the stack holds
    /// the Board page and the filters stay as they are; in memory only.
    public internal(set) var boardPages: [BoardName: BoardList.Pages] = [:]
    /// The page each open page's list is turned to: its access requests', its zones', its
    /// plans', or a plan's phases and items. Kept while the stack holds the page; in memory only.
    public internal(set) var listPages: [PageAddress: Int] = [:]

    /// Each board's export under way, failed or saved (CC-36): what its room's Export says.
    /// Kept in memory only, and never the export itself.
    public internal(set) var exports: [BoardName: BoardExportStatus] = [:]

    // Signing in (CC-37).

    /// The person signed in on this Mac, as the app's Account holds them: nil while nobody is.
    /// A pending request on a board of their organizations is decided as them.
    public var signedIn: SignedInPerson? {
        // CC-41: what was read with another person's session goes (StudioStateAdmin.swift).
        didSet { if signedIn != oldValue { signedInChanged() } }
    }
    /// The decisions this Mac sent, newest last, at most ``sentAtMost``: the board's events they
    /// produce are this Mac's own, which its notifications do not announce back to it.
    public private(set) var sent: [SentWrite] = []
    /// The most decisions ``sent`` keeps.
    public static let sentAtMost = 50

    // An owner's administration (CC-41): StudioStateAdmin.swift.

    /// What the core last answered of each board's members and machines, read with the
    /// session of the person signed in, and how the last change sent from this Mac ended: in
    /// memory only, never written anywhere, and never a credential the board made.
    public internal(set) var admin: [BoardName: BoardAdmin] = [:]

    // Worlds (CC-50).

    /// The world the Studio draws its boards in: Rooms, one room for the board shown, until a
    /// person chooses another, which the app keeps in its defaults (``WorldStore``).
    public private(set) var world: World = .rooms

    // This Mac's sessions (CC-57): Sessions/MacSetup.swift.

    /// This Mac's Claude Code sessions, as the core reported them last: nil until it has. Held
    /// in memory only, and never written anywhere.
    public internal(set) var sessions: SessionsView.Snapshot?
    /// What the app knows of this Mac for them: each board's checkout, where claude and cycle
    /// are, and how the last choice of each went. The choices are kept in the app's defaults
    /// (``MacSetupStore``); nothing else is.
    public internal(set) var mac = MacSetup()

    // A session's start through the gate (CC-60): Sessions/SessionStartWrite.swift.

    /// How the last start of each task ended, by board and task, since the app started: what
    /// its page and its session's say. Held in memory only, and never written anywhere.
    public internal(set) var sessionStarts: [BoardName: [String: SessionStartEnding]] = [:]

    // CC-64: the sessions page's Machines, Sessions/Machines.swift.

    /// The SSH hosts the person named, the last name refused, and the sessions the core read on
    /// each. The hosts are kept in the app's defaults (``HostsStore``); nothing else is.
    public internal(set) var machines = Machines()

    /// The most pages the stack holds: opening one more lets go of the one opened first.
    public static let stackAtMost = 8

    /// The rows of each list a view holds unless the room asks for more: the core's 30.
    public static let rowsAtFirst = 30
    /// The most rows of each list a room asks for: the core's most, so that one board's view
    /// stays under half of the app's 1 MiB line.
    public static let rowsAtMost = 150

    public init(paired: [BoardName] = [], views: [BoardName: Held] = [:], core: StudioCore = .starting, selected: BoardName? = nil) {
        self.paired = paired
        self.views = views
        self.core = core
        self.selected = selected
        if case .running = core { coreRuns = 1 }
    }

    /// Every board the Studio shows, in order: those paired, and any the reader still gives.
    public var boards: [BoardName] {
        Set(paired).union(views.keys).sorted()
    }

    /// The board whose room the window shows: the one chosen, or the first.
    public var shown: BoardName? {
        if let selected, boards.contains(selected) { return selected }
        return boards.first
    }

    /// The boards with a key in use, read from the Keychain at launch and again after a
    /// pairing or an unpairing. A board new to the list is still to be handed to the core,
    /// as it starts or as it is paired: it is not called unheld until that hand-over is over,
    /// or the reader says the core holds it.
    public mutating func pair(_ boards: [BoardName]) {
        handing.formUnion(boards.filter { !paired.contains($0) })
        paired = boards.sorted()
        for board in decisions.keys where !paired.contains(board) {
            decisions[board] = nil
        }
        // A board unpaired takes its pages with it: paired again, it opens on its room.
        for board in Set(stack.compactMap(\.board)).union(rows.keys).union(boardFilters.keys) where !paired.contains(board) {
            forget(board)
        }
    }

    /// Lets go of what the window held of a board no longer paired: its pages, and the rows
    /// its room asked for.
    private mutating func forget(_ board: BoardName) {
        if stack.contains(where: { $0.board == board }) || closedToRoom?.board == board {
            stack = []
            pages = [:]
            lists = [:]
            closedToRoom = nil
            listPages = [:]  // CC-72
        }
        rows[board] = nil
        boardFilters[board] = nil
        boardPages[board] = nil  // CC-72
        admin[board] = nil
    }

    /// A board's view from the reader. A view with nothing read yet, a new core's after a
    /// restart, keeps the rows read before. They stay stale while the new core has said
    /// nothing of the board, unchecked or reading it: what it says next, a failure or its
    /// first read, takes the room's line. A read again over a status the room draws a line
    /// for keeps that status, its message and its time, which the core leaves out while it
    /// reads, until the read settles: all but a key the board no longer takes, which the
    /// core never reads again, so that a read over it is one with the new key a pairing
    /// again brought. A board whose key stopped working stays so until the core says anything
    /// else of it, which it does only with a new key; or, when a core that stopped since said
    /// it, until a read of it works. Any view answers a person's ask to read the board.
    public mutating func receive(_ view: BoardView.Snapshot) {
        guard let board = BoardName(view.board) else { return }
        var incoming = view
        let held = views[board]
        asked.remove(board)
        let isReading = view.status == .updating && held.map { Self.keepsItsLine($0.view.status) } == true
        if isReading, let old = held?.view {
            incoming.status = old.status
            incoming.message = old.message
            incoming.until = old.until
        }
        if incoming.lastOkAt == nil, let old = held?.view, old.lastOkAt != nil {
            incoming.lastOkAt = old.lastOkAt
            incoming.counts = old.counts
            incoming.inProgress = old.inProgress
            incoming.inReview = old.inReview
            incoming.todo = old.todo
            incoming.requests = old.requests
            incoming.zones = old.zones
            incoming.plans = old.plans
        }
        let saidNothing = [.unchecked, .updating].contains(view.status)
        let fromBefore = held.map { $0.isNotPaired && $0.isNotPairedFromBefore && view.status != .ok } ?? false
        let isNotPaired = view.status == .notPaired || fromBefore
        views[board] = Held(
            view: incoming, isStale: (held?.isStale ?? false) && saidNothing, isReading: isReading, isNotPaired: isNotPaired,
            isNotPairedFromBefore: fromBefore && view.status != .notPaired)
    }

    /// Whether the board's key stopped working, as the menu and the window both say it: the
    /// core holds a key for it, and the board refused it with no other key read since.
    public func isNotPaired(_ board: BoardName) -> Bool {
        views[board]?.isNotPaired == true && !isUnheld(board)
    }

    /// A pairing again stored a new key for the board, which the core is being handed: what
    /// the core says of the board next is said with it. A key the board refused stays
    /// refused until the core says anything else of it.
    public mutating func keyStored(_ board: BoardName) {
        views[board]?.isNotPairedFromBefore = false
        // Another key may be another person's: what the board said of the last one is not its.
        decisions[board] = nil
    }

    /// Whether a read again keeps a status's line until it settles: every status the room
    /// draws a line for, all but unchecked, ok and updating, save not paired.
    static func keepsItsLine(_ status: BoardView.Status) -> Bool {
        ![.unchecked, .ok, .updating, .notPaired].contains(status)
    }

    /// The core holds the board no more: it was unpaired.
    public mutating func remove(_ board: String) {
        guard let board = BoardName(board) else { return }
        views[board] = nil
        forget(board)
    }

    /// The core's state. Once a core answers after another has, every room it read before
    /// is stale until the new core reads it, and a key a board refused was refused by a core
    /// that stopped.
    public mutating func coreChanged(_ state: StudioCore) {
        if state.isRunning, !core.isRunning {
            coreRuns += 1
            if coreRuns > 1 {
                for (board, held) in views {
                    if held.view.lastOkAt != nil { views[board]?.isStale = true }
                    if held.isNotPaired { views[board]?.isNotPairedFromBefore = true }
                }
            }
        }
        core = state
    }

    /// Shows a board's room, over no page.
    public mutating func select(_ board: BoardName) {
        selected = board
        stack = []
        pages = [:]
        lists = [:]
        closedToRoom = nil
        forgetListPages()  // CC-72
    }

    /// Shows a world, with no page over it: the pages close, as they do when a board is pressed
    /// in the sidebar (CC-50). A page opened from the world opens over it, and Back shows the
    /// world again, as over a room.
    public mutating func show(_ world: World) {
        self.world = world
        stack = []
        pages = [:]
        lists = [:]
        closedToRoom = nil
        forgetListPages()  // CC-72
    }

    /// The page the window shows over the room: the last opened, while its board is shown.
    public var page: Place? {
        guard let last = stack.last, last.board == shown else { return nil }
        return last
    }

    /// The pages the window holds open, as the core reads them: the stack's, while its board
    /// is shown, the one shown last.
    public var openPages: [PageAddress] {
        guard page != nil else { return [] }
        return stack.compactMap(\.page)
    }

    /// Opens a place inside the app: a room shows its board with no page over it; a page of
    /// the board shown, its Board page among them, goes on top of the stack, or, when the
    /// stack holds it already, the pages over it close; a page of another board shows that
    /// board with the page alone over its room. github.com is not a place in the window:
    /// nothing changes.
    public mutating func open(_ place: Place) {
        guard place.isInApp, let board = place.board else { return }
        closedToRoom = nil
        if case .room = place {
            select(board)
            return
        }
        if page == nil || board != shown {
            selected = board
            stack = []
        }
        if let at = stack.firstIndex(of: place) {
            stack.removeSubrange(stack.index(after: at)...)
        } else if let top = stack.last, top.isSameList(as: place) {
            // Another search, filter or page of the list on top takes its place (CC-33).
            stack[stack.count - 1] = place
        } else {
            stack.append(place)
            if stack.count > Self.stackAtMost { stack.removeFirst(stack.count - Self.stackAtMost) }
        }
        forgetClosedPages()
    }

    /// Goes back: the page shown closes, and the one under it shows, or the room.
    public mutating func back() {
        guard page != nil else { return }
        let closed = stack.removeLast()
        closedToRoom = stack.isEmpty ? closed.roomRow : nil
        forgetClosedPages()
    }

    /// What the core read of a page. Kept only while the stack holds the page. A page the
    /// core opened again, after the window closed or the core started again, says loading
    /// with nothing read: what was read before stays, shown as being read again, until the
    /// new read settles.
    public mutating func receive(_ page: PageView.Snapshot) {
        let address = PageAddress(board: page.board, place: page.place)
        guard stack.contains(where: { $0.page == address }) else { return }
        var incoming = page
        if page.state == .loading, let held = pages[address], held.state != .loading {
            incoming = held
            incoming.updating = true
        }
        pages[address] = incoming
    }

    /// CC-72: what was read of the page at `address` shows as being read again, as its list
    /// turns to another page, until the core answers for it.
    mutating func markUpdating(_ address: PageAddress) {
        pages[address]?.updating = true
    }

    /// What the core last read of a place's page, if anything.
    public func read(_ place: Place) -> PageView.Snapshot? {
        place.page.flatMap { pages[$0] }
    }

    private mutating func forgetClosedPages() {
        let open = Set(stack.compactMap(\.page))
        pages = pages.filter { open.contains($0.key) }
        lists = lists.filter { stack.contains(.board($0.key)) }
        forgetListPages()  // CC-72
    }

    // MARK: - The board's lists (CC-31)

    /// The filters chosen on a board's Board page: none until a person chose one.
    public func filters(of board: BoardName) -> BoardList.Filters {
        boardFilters[board] ?? .unfiltered
    }

    /// A person chose filters on a board's Board page: the lists are asked for again with
    /// them, and the lists held stay shown, as being read again, until the answer comes.
    public mutating func filter(_ board: BoardName, _ filters: BoardList.Filters) {
        let filters = filters.normalized
        // CC-72: other filters list other tasks: each column shows its first page again.
        if filters != self.filters(of: board) { boardPages[board] = nil }
        boardFilters[board] = filters == .unfiltered ? nil : filters
    }

    /// The lists the window shows, with the filters chosen: the board's, while its Board page
    /// is on top. The board reader asks the core for these.
    public var listShown: BoardList.Address? {
        guard case .board(let board) = page else { return nil }
        // CC-72: at the page each column is turned to.
        return BoardList.Address(board: board.description, filters: filters(of: board), pages: pages(of: board))
    }

    /// What the core answered of a board's lists. Kept only while the stack holds its Board
    /// page.
    public mutating func receive(_ list: BoardList.Snapshot) {
        guard let board = BoardName(list.board), stack.contains(.board(board)) else { return }
        lists[board] = list
    }

    /// The boards the core holds a key for, from the board reader: each round of its poll
    /// says them again.
    public mutating func coreHolds(_ boards: [String]) {
        let holds = Set(boards.compactMap { BoardName($0) })
        coreHolds = holds
        handing.subtract(holds)
    }

    /// The core was handed the boards, as a core starts or after a pairing: `boards` is what
    /// its boards.set answered it holds, or nil when it answered nothing, the Keychain not
    /// listing the keys or the core not answering. Every board listed before it is now the
    /// core's or not, as the answer, or failing one the reader, last said.
    public mutating func handedOver(_ boards: [String]?) {
        handing.removeAll()
        if let boards { coreHolds = Set(boards.compactMap { BoardName($0) }) }
    }

    /// Whether nothing reads a board the Studio lists: a core runs and holds no key for it,
    /// as a key the Keychain would not give, or a boards.set that failed, leaves it. A board
    /// with a view is the core's, whatever the reader said of it first.
    public func isUnheld(_ board: BoardName) -> Bool {
        guard core.isRunning, views[board] == nil, let coreHolds else { return false }
        return !coreHolds.contains(board) && !handing.contains(board)
    }

    /// How many rows one of the board's lists that grow asks the core for.
    public func rows(of board: BoardName, _ list: BoardView.GrowingList) -> Int {
        let asked = rows[board] ?? BoardView.ListRows()
        return (list == .inProgress ? asked.inProgress : asked.inReview) ?? Self.rowsAtFirst
    }

    /// A person asked for more of one of a board's lists: 'Show 30 more' under it. Up to
    /// ``rowsAtMost``; the other list stays as it is.
    public mutating func showMore(_ list: BoardView.GrowingList, of board: BoardName) {
        var asked = rows[board] ?? BoardView.ListRows()
        let more = min(rows(of: board, list) + Self.rowsAtFirst, Self.rowsAtMost)
        switch list {
        case .inProgress: asked.inProgress = more
        case .inReview: asked.inReview = more
        }
        rows[board] = asked
    }

    /// A person asked to read a board again: ⌘R or Retry.
    public mutating func ask(_ board: BoardName) {
        asked.insert(board)
        // CC-41: the members and the machines are read again too, while a page shows them.
        admin[board, default: BoardAdmin()].generation += 1
        // CC-82: and a guided setup's wait that stopped waits again.
        resumeSetup(board)
    }

    /// The ask is done: the read it started is over, or the core started none.
    public mutating func answered(_ board: BoardName) {
        asked.remove(board)
    }

    /// How a decision sent from this Mac ended (CC-29). Done, the board's answer named who it
    /// recorded: the next sheet for the board says it. Refused with 403, the board does not
    /// take this Mac's decisions, as on a board with more than one member: its pages say so
    /// over its pending requests, in the board's words, and how to decide them signed in.
    ///
    /// A decision made as the signed-in person (CC-37) changes neither: the name is theirs, and
    /// a refusal of theirs is the board's word on that request, which the sheet showed. `at`:
    /// when it was sent, for a decision the board did or may have done, which ``sent`` keeps.
    public mutating func wrote(_ write: ProposedWrite, _ outcome: WriteOutcome, at: Date? = nil) {
        // CC-75: a project or a repository is the Account window's to show, and goes to no board.
        if case .project = write.kind { return }
        // CC-60: a session's start is kept for its task's page and its session's; it is no
        // decision, and goes to no board.
        if case .session(let session) = write.kind {
            startEnded(write.board, session, outcome)
            return
        }
        // CC-38: a task's write says nothing of decisions; it may name whoever paired the Mac.
        if case .task(let task) = write.kind {
            if let pairer = task.pairer(in: outcome) { decisions[write.board, default: BoardDecisions()].recordedBy = pairer }
            return
        }
        // CC-41: a change of an owner's administration is said on its own pages, and says
        // nothing of the decisions this Mac may send.
        if let change = write.admin {
            wroteAdmin(write.board, change, outcome)
            return
        }
        if let at, outcome.mayHaveHappened, let sentWrite = SentWrite(write, at: at) {
            sent.append(sentWrite)
            if sent.count > Self.sentAtMost { sent.removeFirst(sent.count - Self.sentAtMost) }
        }
        // CC-40: a move's refusal says nothing of decisions; it names whoever paired the Mac when
        // it records an address, not the machine's own label, and only for a move of the Mac's key.
        if case .move = write.kind {
            if write.decider == .pairedMac, case .done(let recordedBy?, _) = outcome, Self.isAddress(recordedBy) {
                decisions[write.board, default: BoardDecisions()].recordedBy = recordedBy
            }
            return
        }
        // What a board said of a plan's write is not what it says of decisions (CC-39).
        guard case .decide = write.kind else { return }
        guard write.decider == .pairedMac else { return }
        var said = decisions[write.board] ?? BoardDecisions()
        switch outcome {
        case .done(let recordedBy, _):
            if let recordedBy { said.recordedBy = recordedBy }
        case .refused(let http, let message, _):
            if http == 403 { said.refusal = message }
        // CC-62: .ran is a move's, run as cycle: never a decision's.
        case .failed, .changed, .made, .ran:
            return
        }
        decisions[write.board] = said
    }
}

/// What a board said of the decisions sent from this Mac (CC-29).
public struct BoardDecisions: Equatable, Sendable {
    /// The board's own words when it refused a decision from this Mac with 403: on a board with
    /// more than one member, a paired Mac's key cannot be the one that says yes. Until then,
    /// nil, and the pages offer Approve and Deny.
    public var refusal: String?
    /// The name the board recorded for a decision from this Mac: whoever paired it.
    public var recordedBy: String?

    public init(refusal: String? = nil, recordedBy: String? = nil) {
        self.refusal = refusal
        self.recordedBy = recordedBy
    }
}
