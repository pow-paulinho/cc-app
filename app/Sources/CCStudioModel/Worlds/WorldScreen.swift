import CCBoardView
import Foundation

/// What a world shows at one moment (CC-50): every board paired with this Mac at once, in the
/// sidebar's order, each as its sidebar row and its room say it; the board the person chose;
/// and what waits on the person across every board. ``WorldPresenter`` makes it from the
/// Studio's state with the room's own words. A world lays it out, emits a ``WorldIntent`` for
/// what a person presses, and decides nothing: no date, count, word or place is made there.
public struct WorldScreen: Equatable, Sendable {
    /// The world it is drawn in.
    public let world: World
    /// Every paired board, in the sidebar's order.
    public let boards: [WorldBoard]
    /// The board the person chose, which the sidebar shows selected and a world shows first or
    /// apart: the one pressed last, or the first. Nil while no board is paired.
    public let focus: BoardName?
    /// What waits on the person across every board.
    public let waiting: WorldWaiting
    /// The locale the room writes its counts in (CC-55): a world that counts what it leaves out
    /// words its count as the room words its own, 1,470 in English.
    public var locale = Locale(identifier: "en_US_POSIX")
    /// This Mac's agent sessions in the paired boards' checkouts (CC-63), each as its board's
    /// sessions page words it: what the Terminal tables.
    public var sessions = WorldSessions()
    /// What happened on the paired boards (CC-63), newest first: the boards' own events their
    /// views hold, each as the notifications word it.
    public var events = WorldEvents()
}

/// One paired board in a world: its sidebar row, whether its last read worked, its counts,
/// what waits on the person and what is working, each in its room's words.
public struct WorldBoard: Equatable, Sendable, Identifiable {
    public let board: BoardName
    /// The board's row in the sidebar: its name, 'N waiting' or 'Not paired any more', what
    /// VoiceOver reads for it, and whether it is the board the person chose.
    public let row: BoardRow
    /// Whether its last read worked, and the room's line when it did not.
    public let read: WorldRead
    /// 'Updated 12 s ago', 'Updating…' or 'Not read yet', as the room's top bar says it.
    public let lastRead: String
    /// Its counts of Triage, Todo, In Progress, In Review and Done, as the room shows them.
    public let counts: CountsRow?
    /// '12 tasks · Board': the room's way to the board's Board page. Nil once the board's key
    /// stopped working.
    public let boardPage: LinkRow?
    /// What waits on the person: its pending access requests, one by one, and its tasks In
    /// Review. Nil while the room shows no Waiting list.
    public let waiting: WorldList?
    /// What is working: its tasks In Progress, each with its grant and whether a request of its
    /// waits on the person. Nil while the room shows no In Progress list.
    public let working: WorldList?

    public var id: BoardName { board }
    /// `tenant/repo`.
    public var name: String { row.text }
    /// Whether it is the board the person chose: ``WorldScreen/focus``.
    public var isFocus: Bool { row.isSelected }
}

/// Whether a board's last read worked, as its room says it.
public enum WorldRead: Equatable, Sendable {
    /// It did, and what the room shows is current.
    case current
    /// Nothing has been read of the board yet: the room's line, 'Reading pow/cc-app for the
    /// first time…', busy while a read is under way.
    case loading(RoomLoading)
    /// The board, or the core, is not as it should be: the room's line, in its tone, with the
    /// board's own words when it sent some. What the board shows is its last good read, if any.
    case notice(WorldNotice)
    /// The board stopped taking this Mac's key: the room's line, and none of the board's rows.
    case notPaired(WorldNotice)

    /// Whether the board's last read worked, and nothing since says otherwise.
    public var worked: Bool { self == .current }
}

/// A room's line, as a world shows it: its tone and its words. The room's button, Retry or
/// Pair again, stays the room's: a world asks for no read and opens no other window.
public struct WorldNotice: Equatable, Sendable {
    public let tone: StudioTone
    public let text: String
}

/// One of a board's lists in a world, with the room's title, count and words for an empty
/// list: what waits on the person, or what is working.
public struct WorldList: Equatable, Sendable {
    /// 'Waiting' or 'In Progress', as the room titles the list.
    public let title: String
    /// How many, as the room counts them: requests and tasks In Review together, for what
    /// waits.
    public let count: String
    /// '2 access requests': the room's row of them, which opens the board's access requests.
    /// Nil while none waits, and on the list of what is working.
    public let requests: LinkRow?
    /// Its items, in the room's order: each pending access request the board's view holds,
    /// then the tasks In Review; or the tasks In Progress.
    public let items: [WorldItem]
    /// 'N more not listed here', when the board's view left tasks out: the board's Board page,
    /// which lists them.
    public let more: LinkRow?
    /// What the room says while the list is empty.
    public let empty: String?
    /// How many tasks the board's view left out, which ``more`` counts (CC-55): a world that
    /// leaves more of them out counts them together. 0 while it left none out.
    public var leftOut = 0
}

/// One thing a world shows on a board, with its words and the place it opens: a pending
/// access request, a task In Review or a task In Progress. A task's words and place are its
/// row's in the room. A request, which the room counts in one row, has the Island's words for
/// it, and opens what that row opens: the board's access requests.
public struct WorldItem: Equatable, Sendable, Identifiable {
    /// What an item is.
    public enum Kind: Hashable, Sendable {
        /// A pending access request, which waits on the person's decision.
        case request
        /// A task In Review, which waits on the person's review.
        case review
        /// A task In Progress, at work under its grant.
        case working
    }

    /// What an item is across screens: its board, its kind and its id.
    public struct Key: Hashable, Sendable {
        public let board: BoardName
        public let kind: Kind
        /// The request's id, such as REQ-12, or the task's, such as CC-14.
        public let id: String

        public init(board: BoardName, kind: Kind, id: String) {
            self.board = board
            self.kind = kind
            self.id = id
        }
    }

    public let key: Key
    /// The task's id, such as CC-14: for a request, the task it is for.
    public let task: String
    /// A task's title; for a request, its id and what it asks for: 'REQ-12 · write to schema'.
    public let title: String
    /// A task In Progress's plan chip: 'P-1 #10'.
    public let plan: String?
    /// A task In Progress's grant, 'Grant · 3h 12m left'; when a task In Review was last
    /// updated; how long ago a request was made.
    public let detail: String?
    /// The detail's colour, when it needs one: an expired grant.
    public let detailTone: StudioTone?
    /// A task In Review's review signals, as the room flags its row.
    public let flags: [Chip]
    /// For a task In Progress, '1 access request' while a request of its waits on the person's
    /// decision: the room's row for those requests, which opens the board's access requests.
    public let requests: LinkRow?
    /// What VoiceOver reads: the room's words for the row, then, for a task In Progress, those
    /// of its requests that wait.
    public let voiceOver: String
    /// Where it opens: the task's page, or the board's access requests.
    public let place: Place

    public var id: Key { key }
    public var kind: Kind { key.kind }
    public var board: BoardName { key.board }
    /// Whether it waits on the person: a request, a task In Review, or a task In Progress with a
    /// request that does.
    public var waitsOnPerson: Bool { kind != .working || requests != nil }
}

/// What waits on the person across every board: the pending access requests and the tasks In
/// Review of each board, in the sidebar's order of the boards.
public struct WorldWaiting: Equatable, Sendable {
    /// '7 waiting': every board's pending access requests and tasks In Review together, as the
    /// sidebar counts each board's and the Island adds them up. Nil while nothing waits, and
    /// until a board has been read.
    public let count: String?
    /// '2 requests · 5 in review', as the menu words a board's. Nil while nothing waits.
    public let parts: String?
    /// What VoiceOver reads for it: '7 waiting, 2 requests, 5 in review', 'Nothing waiting',
    /// 'Not read yet', or 'No board is paired with this Mac'.
    public let voiceOver: String
    /// Every pending access request the boards' views hold, board by board. With more than one
    /// board paired, VoiceOver reads each with its board: '…, on pow/cc-app'.
    public let requests: [WorldItem]
    /// Every task In Review the boards' views hold, board by board, read as the requests are.
    public let review: [WorldItem]
    /// How many wait, as ``count`` counts them (CC-55): a world that lists fewer counts the
    /// rest, the requests and tasks the boards' views left out among them. 0 while nothing waits.
    public var total = 0
}
