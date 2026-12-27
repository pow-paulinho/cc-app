import CCBoardView
import Foundation

/// CC's menu at one moment: every row it shows, what VoiceOver reads for it, and what it
/// does. ``MenuPresenter`` makes it from the same ``StudioState`` the Studio draws, so the
/// menu and the window show one state; the menu's view lays it out and decides nothing.
public struct MenuScreen: Equatable, Sendable {
    /// Open CC, first: the Studio.
    public let openStudio: MenuRow
    /// Find…, with ⌘K: the Studio's find panel, over it (CC-24).
    public let find: MenuRow
    /// Open the Island, with its shortcut: the Island opened, its first row chosen (CC-28).
    /// The menu shows it while the Island is shown.
    public let openIsland: MenuRow
    /// A section per board the Studio lists, in its order.
    public let sections: [MenuSection]
    /// What the menu says while no board is paired.
    public let empty: String?
    /// Pair a board…: the pairing window.
    public let pairBoard: MenuRow
    /// Unpair…, one row per board this Mac holds a key for.
    public let unpair: [MenuRow]
    /// The submenu that holds the Unpair rows.
    public let unpairTitle: String
    /// Notifications…: Settings, at its Notifications tab (CC-7, CC-77).
    public let notifications: MenuRow
    /// While notifications are off for CC in System Settings, one line that says so and opens
    /// System Settings at Notifications: never the console.
    public let notificationsOff: MenuRow?
    /// Show the Island: the setting that shows the Island or takes it away, checked while it
    /// shows (CC-28).
    public let showIsland: String
    /// Quit CC.
    public let quit: MenuRow
    /// Sign in…, or who is signed in (CC-37): Settings, at its Account tab (CC-77).
    public var account: MenuRow = MenuRow(text: AccountPresenter.menuSignIn, voiceOver: "Sign in to CC", action: .showAccount)
    /// CC-77: Settings…, with ⌘,: the Settings window, at the tab it showed last.
    public var settings: MenuRow = MenuRow(
        text: SettingsPresenter.menuText, voiceOver: SettingsPresenter.title, action: .showSettings)
}

/// One board in the menu: the board's row, its parts, its state when it is not current,
/// and its rows.
public struct MenuSection: Equatable, Sendable, Identifiable {
    public let board: BoardName
    /// '<tenant>/<repo> · N waiting · M working', or `tenant/repo` alone until the counts are
    /// known, which brings the Studio forward at the board's room. VoiceOver reads
    /// '<tenant>/<repo>, N waiting, M working'.
    public let header: MenuRow
    /// What N and M are made of: '2 requests · 5 in review · 1 question · 3 working', each part
    /// left out at zero. Nil until the board has been read, and once its key stopped working.
    public let parts: String?
    /// Why the parts may not be current: 'Cannot be reached · last good read at 14:02', 'Not
    /// paired any more', 'Reading for the first time…'. Nil while the board reads as it should.
    public let status: String?
    /// The pending access requests, as one row; the tasks In Review, then In Progress, at
    /// most ``MenuPresenter/tasksPerBoard``; and 'N more in the Studio'.
    public let rows: [MenuRow]
    /// 'Board · 12 tasks': the board's Board page in the Studio (CC-31). Nil once the
    /// board's key stopped working.
    public var boardPage: MenuRow? = nil
    /// New task…: the Studio, forward, with the form (CC-38). Nil while nothing could send
    /// it: the core is not running, or the board does not take the key.
    public var newTask: MenuRow? = nil

    public var id: BoardName { board }
}

/// A row of the menu that does something.
public struct MenuRow: Equatable, Sendable {
    public let text: String
    public let voiceOver: String
    public let action: MenuAction
}

/// What a row of the menu does. ``open(_:)`` goes to the Studio's own
/// ``StudioActions/open``, the one route every place opens through: the Studio comes
/// forward at the place's page.
public enum MenuAction: Equatable, Sendable {
    /// Open CC: the Studio.
    case openStudio
    /// Find…: the find panel, over the Studio, with the app brought forward first.
    case find
    /// Open the Island: the Island opened from the keyboard, its first row chosen (CC-28).
    case openIsland
    /// A place: the Studio, forward, at its page.
    case open(Place)
    /// Pair a board…: the pairing window.
    case showPairing
    /// Unpair…: the pairing window, at the board's unpairing.
    case unpair(BoardName)
    /// Notifications…: Settings, at its Notifications tab (CC-77).
    case showNotifications
    /// The system's Notifications settings, a pane of the Mac's own: not a place, and not the
    /// console.
    case openNotificationSettings
    /// Quit CC.
    case quit
    /// New task…: the Studio, forward, with the form (CC-38).
    case compose(TaskFormKind)
    /// The Account window: sign in, who is signed in, the person's sessions (CC-37), now
    /// Settings, at its Account tab (CC-77).
    case showAccount
    /// CC-77: Settings…, with ⌘,: the Settings window, at the tab it showed last.
    case showSettings

    /// The place the row opens, if it opens one.
    public var place: Place? {
        if case .open(let place) = self { return place }
        return nil
    }

    // MARK: - CC-77

    /// The tab of Settings the row opens: the account row's Account, and Notifications…'s
    /// Notifications. Nil for Settings…, which opens at the tab shown last, and for every row
    /// that opens no Settings.
    public var settingsTab: SettingsTab? {
        switch self {
        case .showAccount: .account
        case .showNotifications: .notifications
        default: nil
        }
    }

    /// Whether the row opens Settings, at a tab of its own or at the tab shown last.
    public var opensSettings: Bool {
        self == .showSettings || settingsTab != nil
    }
}

/// CC's menu, from the Studio's state: per board 'N waiting · M working', what they are made
/// of, and the rows that wait on it or are under way, each opening its page in the Studio.
public enum MenuPresenter {
    /// The most task rows a board's section shows. Two boards' sections then take at most
    /// ten rows each, and the whole menu stays under thirty: it opens whole, without
    /// scrolling, on a 13-inch Mac at its default resolution. The rest is one row away, in
    /// the Studio.
    public static let tasksPerBoard = 5

    /// The longest title a task row shows, in characters, ellipsis included: a menu is as wide
    /// as its widest row.
    public static let titleLength = 48

    /// The Find… row's words, which ⌘K opens too.
    public static let findText = "Find…"

    /// The whole menu. `keyed`: every board this Mac holds a key for, which Unpair… lists.
    /// `notificationsDenied`: System Settings has notifications off for CC.
    public static func screen(
        _ state: StudioState, keyed: [BoardName], context: StudioContext, notificationsDenied: Bool = false
    ) -> MenuScreen {
        let sections = state.boards.map { board in
            var made = section(
                board, held: state.views[board], core: state.core, unheld: state.isUnheld(board),
                questions: state.questions(on: board).count, context: context)
            made.newTask = newTask(board, state: state)  // CC-38
            return made
        }
        var screen = MenuScreen(
            openStudio: MenuRow(text: "Open CC", voiceOver: "Open CC", action: .openStudio),
            find: MenuRow(text: findText, voiceOver: FindPresenter.placeholder, action: .find),
            openIsland: MenuRow(
                text: IslandPresenter.openText, voiceOver: IslandPresenter.openText, action: .openIsland),
            sections: sections,
            empty: sections.isEmpty ? StudioPresenter.emptyRoom.title : nil,
            pairBoard: MenuRow(text: StudioPresenter.pairBoard, voiceOver: "Pair a board", action: .showPairing),
            unpair: keyed.sorted().map { board in
                MenuRow(text: "\(board.description)…", voiceOver: "Unpair \(board.description)", action: .unpair(board))
            },
            unpairTitle: "Unpair",
            notifications: MenuRow(
                text: NotificationsPresenter.open, voiceOver: NotificationsPresenter.title, action: .showNotifications),
            notificationsOff: notificationsDenied
                ? MenuRow(
                    text: "Notifications are off · \(NotificationsPresenter.openSettings)…",
                    voiceOver: "\(NotificationsPresenter.deniedText). \(NotificationsPresenter.openSettings)",
                    action: .openNotificationSettings) : nil,
            showIsland: IslandPresenter.settingText,
            quit: MenuRow(text: "Quit CC", voiceOver: "Quit CC", action: .quit))
        // Who is signed in on this Mac (CC-37).
        if let person = state.signedIn {
            screen.account = MenuRow(
                text: AccountPresenter.menuSignedIn(person.email), voiceOver: "Signed in to CC as \(person.email). Account",
                action: .showAccount)
        }
        return screen
    }

    /// A board's section. `unheld`: the core holds no key for it, so nothing reads it.
    /// `questions`: how many questions of the sessions the owner started wait on it (CC-67),
    /// which its counts add once the board has been read.
    public static func section(
        _ board: BoardName, held: StudioState.Held?, core: StudioCore, unheld: Bool = false, questions: Int = 0,
        context: StudioContext
    ) -> MenuSection {
        let name = board.description
        let view = held?.view
        let boardLink = MenuAction.open(.room(board))
        if held?.isNotPaired == true, !unheld {
            // The board stopped taking the key: nothing it said before counts, not even
            // while a core starts again, until a read with a key works.
            return MenuSection(
                board: board,
                header: MenuRow(text: name, voiceOver: "\(name), not paired any more", action: boardLink),
                parts: nil, status: "\(StudioPresenter.notPairedWords) · pair it again to read it", rows: [])
        }
        let status = Self.status(board, held: held, core: core, unheld: unheld, context: context)
        let boardPage = BoardPagePresenter.menuRow(board, view: view, context: context)
        guard let view, let tally = tally(view, questions: questions) else {
            return MenuSection(
                board: board, header: MenuRow(text: name, voiceOver: "\(name), not read yet", action: boardLink),
                parts: nil, status: status, rows: [], boardPage: boardPage)
        }
        let (waiting, working) = (tally.waiting, tally.working)
        let requests = view.requests?.total ?? 0
        let review = view.counts?.inReview ?? view.inReview?.total ?? 0
        let spoken = "\(name), \(number(waiting, context)) waiting, \(number(working, context)) working"
        let shown = "\(name) · \(number(waiting, context)) waiting · \(number(working, context)) working"
        return MenuSection(
            board: board,
            header: MenuRow(text: shown, voiceOver: status.map { "\(spoken), \($0)" } ?? spoken, action: boardLink),
            parts: parts(requests: requests, review: review, questions: questions, working: working, context: context),
            status: status,
            rows: rows(view, board: board, context: context), boardPage: boardPage)
    }

    /// A board's 'N waiting · M working', as the menu counts it: N its pending access requests,
    /// its tasks In Review and the `questions` of the sessions the owner started (CC-67), M its
    /// tasks In Progress, whoever they are for. Nil until the board has been read. The Island
    /// counts with it too (CC-28), so the two never disagree.
    public static func tally(_ view: BoardView.Snapshot, questions: Int = 0) -> (waiting: Int, working: Int)? {
        guard let waiting = StudioPresenter.waiting(in: view) else { return nil }
        return (waiting + questions, view.counts?.inProgress ?? view.inProgress?.total ?? 0)
    }

    /// '2 requests · 5 in review · 1 question · 3 working', each part left out at zero, or
    /// 'Nothing waiting or working' when all are.
    public static func parts(requests: Int, review: Int, questions: Int = 0, working: Int, context: StudioContext) -> String {
        var parts: [String] = []
        if requests > 0 { parts.append("\(number(requests, context)) \(requests == 1 ? "request" : "requests")") }
        if review > 0 { parts.append("\(number(review, context)) in review") }
        // CC-67: the questions of the sessions the owner started.
        if questions > 0 { parts.append("\(number(questions, context)) \(questions == 1 ? "question" : "questions")") }
        if working > 0 { parts.append("\(number(working, context)) working") }
        return parts.isEmpty ? "Nothing waiting or working" : parts.joined(separator: " · ")
    }

    /// The board's rows: its pending access requests as one row, then its tasks In Review and
    /// In Progress, at most ``tasksPerBoard``, then 'N more in the Studio' for the rest.
    static func rows(_ view: BoardView.Snapshot, board: BoardName, context: StudioContext) -> [MenuRow] {
        var rows: [MenuRow] = []
        if let requests = StudioPresenter.requestsRow(view, context: context) {
            rows.append(MenuRow(text: requests.text, voiceOver: requests.voiceOver, action: .open(requests.place)))
        }
        // CC-72: each with the console's card flags that apply.
        let review = (view.inReview?.rows ?? []).map { task in
            let flags = TaskFlag.of(state: "In Review", signals: task.signals ?? [], openPrs: task.openPrs, grantExpires: nil, now: context.now)
            return (id: task.id, title: task.title, state: "In Review", flags: flags)
        }
        let progress = (view.inProgress?.rows ?? []).map { task in
            let flags = TaskFlag.of(
                state: "In Progress", signals: task.signals ?? [], openPrs: task.openPrs, grantExpires: TaskFlag.expiry(of: task.grant),
                now: context.now)
            return (id: task.id, title: task.title, state: "In Progress", flags: flags)
        }
        let tasks = review + progress
        let shown = tasks.prefix(tasksPerBoard)
        for task in shown {
            rows.append(taskRow(id: task.id, title: task.title, state: task.state, board: board, context: context, flags: task.flags))
        }
        let total =
            (view.counts?.inReview ?? view.inReview?.total ?? 0) + (view.counts?.inProgress ?? view.inProgress?.total ?? 0)
        let more = max(total - shown.count, 0)
        if more > 0 {
            let count = number(more, context)
            rows.append(
                MenuRow(
                    text: "\(count) more in the Studio", voiceOver: "\(count) more \(more == 1 ? "task" : "tasks"), in the Studio",
                    action: .open(.room(board))))
        }
        return rows
    }

    /// A task: 'CC-12 · Its title · In Review', which opens its page in the Studio, with its
    /// review signals after its state (CC-35): 'CC-12 · Its title · In Review · PR merged'.
    /// VoiceOver reads '<id>, <title>, <state>' and each signal.
    public static func taskRow(
        id: String, title: String, state: String, board: BoardName, context: StudioContext, signals: [BoardView.Signal] = []
    ) -> MenuRow {
        taskRow(id: id, title: title, state: state, board: board, context: context, flags: signals.map(TaskFlag.init))
    }

    /// A task with the console's card flags that apply after its state (CC-72): 'CC-12 · Its
    /// title · In Progress · 1 PR open · Grant expired'. VoiceOver reads '<id>, <title>, <state>'
    /// and each flag.
    public static func taskRow(
        id: String, title: String, state: String, board: BoardName, context: StudioContext, flags: [TaskFlag]
    ) -> MenuRow {
        MenuRow(
            text: ([id, cut(title), state] + flags.map { $0.text(context) }).joined(separator: " · "),
            voiceOver: ([id, title, state] + flags.spoken(context)).joined(separator: ", "), action: .open(.task(board, id)))
    }

    /// Why the section's parts may not be current, in a few words, with the time of the last
    /// good read when there was one. Nil while the board reads as it should.
    static func status(
        _ board: BoardName, held: StudioState.Held?, core: StudioCore, unheld: Bool, context: StudioContext
    ) -> String? {
        let view = held?.view
        let read = view?.lastOkAt.flatMap(PairingPresenter.date)
        let last = read.map { "last good read at \(clockTime($0, context: context))" }
        func with(_ text: String) -> String { [text, last].compactMap { $0 }.joined(separator: " · ") }
        switch core {
        case .stopped: return with("The core stopped")
        case .starting: return read == nil ? "Starting the core…" : with("Not updating while the core starts")
        case .running: break
        }
        if unheld { return "No key CC can use · pair it again to read it" }
        if held?.isStale == true, read != nil { return with("From before the core started again") }
        switch view?.status {
        case nil, .unchecked, .updating, .ok:
            return read == nil ? "Reading for the first time…" : nil
        case .unreachable:
            return with("Cannot be reached")
        case .notPaired:
            return with("Not paired any more")
        case .paused:
            let until = view?.until.flatMap(PairingPresenter.date).flatMap { $0 > context.now ? $0 : nil }
            return with(until.map { "Asked this Mac to slow down · reads again at \(clockTime($0, context: context))" } ?? "Asked this Mac to slow down")
        case .wrongBoard:
            return with("Not a board at this address")
        case .tooOld:
            return with("Needs a newer CC")
        case .outsidePerimeter:
            return with("Something stands between this Mac and the board")
        case .rejected:
            return with("Refused this Mac's read")
        }
    }

    /// A time of day in the context's locale and time zone: the day too, unless it is today.
    /// A menu is not drawn again while it is open, so its times are clock times, never 'ago'.
    public static func clockTime(_ date: Date, context: StudioContext) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = context.timeZone
        let formatter = DateFormatter()
        formatter.locale = context.locale
        formatter.timeZone = context.timeZone
        formatter.dateStyle = calendar.isDate(date, inSameDayAs: context.now) ? .none : .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// A title cut to ``titleLength`` characters, ellipsis included.
    static func cut(_ title: String) -> String {
        guard title.count > titleLength else { return title }
        return String(title.prefix(titleLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    static func number(_ value: Int, _ context: StudioContext) -> String {
        StudioPresenter.number(value, context)
    }
}
