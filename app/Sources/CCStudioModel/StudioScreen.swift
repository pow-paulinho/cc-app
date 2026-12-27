import CCBoardView
import Foundation

/// The Studio's content at one moment: every word it shows, every row and the place each opens.
/// ``StudioPresenter`` makes it from what the Studio holds; the view lays it out and decides
/// nothing: no date, count or link is formatted there.
public struct StudioScreen: Equatable, Sendable {
    /// The sidebar's paired boards, in order.
    public let boards: [BoardRow]
    /// The room of the board shown, while a board is paired and the world is Rooms.
    public let room: Room?
    /// The page open over the room, which the window shows in its place: a task, the
    /// board's access requests, its zones, its plans or a plan.
    public let page: PageScreen?
    /// What the window shows while no board is paired.
    public let empty: EmptyRoom?
    public let thisMac: ThisMacCard
    /// The appearance chosen, as the app's one store holds it. The sidebar no longer shows it:
    /// Settings' General tab does (CC-77).
    public let appearance: Appearance
    /// While the room shows after Back closed a page over it: the place of the room's row
    /// that opened that page, which takes focus again.
    public var focusOnReturn: Place? = nil
    /// The world the boards are drawn in while it is not Rooms (CC-50): every paired board at
    /// once, in the room's place, and the room is nil. A page opens over it as over the room,
    /// and Back shows it again, focus going back to the item that opened the page, as
    /// ``focusOnReturn`` says. While no board is paired, the window shows ``empty`` in every
    /// world. Nil in Rooms.
    public var world: WorldScreen? = nil
    /// The switcher over the sidebar's boards, which lists the worlds: nil while there are fewer
    /// than two, as while Rooms is the only one.
    public var worlds: WorldSwitcher? = nil

    /// The sidebar's heading over the boards.
    public static let boardsTitle = "Boards"
}

/// How a line of the room reads: the design system's semantic colours.
public enum StudioTone: String, Sendable {
    case info, warning, danger
}

/// A row or a button that opens a place: a page inside the app, the console, or a pull request
/// or a commit on github.com (CC-36).
public struct LinkRow: Equatable, Sendable {
    public let text: String
    public let voiceOver: String
    public let place: Place
    /// What it does before it does it, on or under it, for one that leaves the app: 'Opens
    /// dash.commitcycle.com in your browser'.
    public let hint: String?

    public init(text: String, voiceOver: String, place: Place, hint: String? = nil) {
        self.text = text
        self.voiceOver = voiceOver
        self.place = place
        self.hint = hint
    }
}

/// The row a capped list ends with: 'Show 30 more', which lists more of it in place.
public struct MoreRow: Equatable, Sendable {
    public let text: String
    public let voiceOver: String
    public let board: BoardName
    /// The list it lists more of: the tasks In Progress or the tasks In Review.
    public let list: BoardView.GrowingList
    /// False once the room lists as many rows as it can: the row then only says how many
    /// it leaves out.
    public let canShowMore: Bool
}

/// A paired board in the sidebar: pressed, the window shows its room.
public struct BoardRow: Equatable, Sendable, Identifiable {
    public let board: BoardName
    /// `tenant/repo`.
    public let text: String
    /// 'N waiting': pending access requests, tasks In Review and the questions of the sessions
    /// the person started (CC-67). Nil at 0, and once the board's key stopped working.
    public let waiting: String?
    /// 'Not paired any more' once the board's key stopped working, where 'N waiting' was.
    public let notPaired: String?
    public let voiceOver: String
    public let isSelected: Bool

    public var id: BoardName { board }
}

/// A board's room: what the board holds, as the core last read it.
public struct Room: Equatable, Sendable {
    public let board: BoardName
    /// `tenant/repo`.
    public let title: String
    /// 'Updated 12 s ago', 'Updating…' or 'Not read yet'.
    public let lastRead: String
    /// New task…, the form inside the app (CC-38). Nil while nothing could send it: the core
    /// is not running, or the board does not take the key, or nothing reads it.
    public let newTask: ActionButton?
    /// One line at the top of the room, when the board or the core is not as it should be.
    public let notice: Notice?
    /// What the room says while nothing has been read of the board yet.
    public let loading: RoomLoading?
    public let counts: CountsRow?
    public let inProgress: TaskList?
    public let waiting: WaitingList?
    /// '4 zones · Zone map', or 'No zones agreed yet': the zones page.
    public let zones: LinkRow?
    /// '2 plans · Plans', or 'No plans yet': the plans page.
    public let plans: LinkRow?
    /// '12 tasks · Board', or 'Board' until the counts are read: the Board page (CC-31). Nil
    /// once the board's key stopped working.
    public var boardPage: LinkRow? = nil
    /// 'Audit trail': its page (CC-33).
    public var audit: LinkRow? = nil
    /// 'File history': the files changed most recently, and any file's history (CC-33).
    public var files: LinkRow? = nil
    /// '2 owners · Owners', or 'No owners yet': the owners' page (CC-34). Nil once the
    /// board's key stopped working.
    public var owners: LinkRow? = nil
    /// 'Settings · Members · Machines': the board's settings (CC-34), and from them its members
    /// and machines (CC-41). Nil until the board's counts are read, and once its key stopped
    /// working.
    public var settings: LinkRow? = nil
    /// The board's GitHub page and its proof queue (CC-36).
    public let github: LinkRow?
    /// Export: the board's export saved to a file the person chooses (CC-36).
    public let export: RoomExport?
    /// '2 sessions · Agent sessions', or 'Agent sessions': this Mac's sessions in the board's
    /// checkouts, and its checkout on this Mac (CC-57).
    public var sessions: LinkRow? = nil
}

/// A room with nothing read yet: what it waits for, and whether a read is under way.
public struct RoomLoading: Equatable, Sendable {
    public let text: String
    /// A read is under way: the room shows it is working.
    public let isBusy: Bool
}

/// A line at the top of a room, with at most one button.
public struct Notice: Equatable, Sendable {
    public let tone: StudioTone
    public let text: String
    public let button: NoticeButton?
}

/// A notice's button: Retry, or Pair again.
public struct NoticeButton: Equatable, Sendable {
    public let label: String
    public let action: StudioAction
    /// The read it asks for is under way, or asked for and not yet begun: the button shows
    /// it is working, and pressing it again asks for nothing more.
    public let isBusy: Bool

    public init(label: String, action: StudioAction, isBusy: Bool = false) {
        self.label = label
        self.action = action
        self.isBusy = isBusy
    }
}

/// The counts of a board's tasks.
public struct CountsRow: Equatable, Sendable {
    public struct Count: Equatable, Sendable, Identifiable {
        public let label: String
        public let value: String
        public var id: String { label }
    }

    /// Triage, Todo, In Progress, In Review and Done, in that order.
    public let counts: [Count]
    public let voiceOver: String
}

/// A task: pressed, its page opens.
public struct TaskRow: Equatable, Sendable, Identifiable {
    /// The task's id, such as CC-14.
    public let id: String
    public let title: String
    /// The plan chip, such as 'P-1 #10'.
    public let plan: String?
    /// Its grant, for a task In Progress; when it was updated, for one In Review.
    public let detail: String
    /// The detail's colour, when it needs one: an expired grant.
    public let detailTone: StudioTone?
    public let voiceOver: String
    public let place: Place
    /// The console's card flags of the task, as its board flags its card: a task In Review's
    /// review signals (CC-35), and every flag that applies, in any state (CC-72).
    public var flags: [Chip] = []
}

/// The tasks In Progress.
public struct TaskList: Equatable, Sendable {
    public let title: String
    /// How many, as the counts have it.
    public let count: String
    public let rows: [TaskRow]
    /// 'Show 30 more', when the view left some out.
    public let more: MoreRow?
    /// What the list says when it is empty.
    public let empty: String?
}

/// What waits on the board: its pending access requests, the questions of the sessions the
/// person started (CC-67), and its tasks In Review.
public struct WaitingList: Equatable, Sendable {
    public let title: String
    /// How many: requests, tasks In Review and questions (CC-67) together.
    public let count: String
    /// '2 access requests', when there are any: the requests page.
    public let requests: LinkRow?
    public let review: [TaskRow]
    /// 'Show 30 more', when the view left some tasks In Review out.
    public let more: MoreRow?
    /// What the list says when nothing waits.
    public let empty: String?
    /// The questions of the sessions the person started on the board (CC-67), the newest first:
    /// after the requests, before the tasks In Review. Each opens its session's place.
    public var questions: [QuestionRow] = []
    /// Under the questions: 'In the session only. Not on the board's record.' Nil while there
    /// are none.
    public var questionsNote: String? = nil
}

/// The sidebar's card about this Mac.
public struct ThisMacCard: Equatable, Sendable {
    public let title: String
    /// 'Core running · cc-core <version>', 'Starting the core…' or 'The core stopped'.
    public let core: String
    /// The core line's colour, when it needs one: a core that stopped.
    public let coreTone: StudioTone?
    /// 'This Mac's keys read, and send a decision only once you confirm it with Touch ID.'
    public let note: String
    /// Pair a board…, which opens the pairing window.
    public let pair: String
    /// Notifications…, which opens Settings at its Notifications tab (CC-7, CC-77).
    public let notifications: String
    /// '3 sessions · 2 terminals kept running when you close the window': this Mac's sessions,
    /// and the terminals the app's herdr-core keeps (CC-57). Nil while the core is not running
    /// or has not reported them.
    public var sessions: String? = nil
}

/// The room's place while no board is paired: what will be here, and how to start.
public struct EmptyRoom: Equatable, Sendable {
    public let title: String
    public let text: String
    /// Pair a board…, which opens the pairing window.
    public let button: String
}
