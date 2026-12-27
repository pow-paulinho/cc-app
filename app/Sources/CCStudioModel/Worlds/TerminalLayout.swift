import CCBoardView
import Foundation

/// The Terminal (CC-63): every paired board's agent sessions in one table, what waits on the
/// person above it, and the latest events below, in a grid of a monospaced type's characters.
/// The view measures how many characters the panel holds across, `cells`, and draws each cell
/// in its column; this decides which columns there is room for, how wide each is, and where
/// each line's words are cut.
///
/// Keys drive it: each line is a control, the arrows move from line to line, Return opens a
/// line's place, and a letter opens a page of its task's or its board's, each listed in the
/// table's footer. The cc> line takes a few words (``TerminalCommand``). Everything a key or a
/// command does is a ``WorldIntent``, a place to open or a world to show; the rest only moves
/// focus. Nothing in it types into a session or runs anything, and it shows only what the
/// Studio's state holds.
public struct TerminalLayout: Equatable, Sendable {
    /// A text's colour in the grid: the design system's, on the panel's ground.
    public enum Ink: Hashable, Sendable {
        /// text-primary: what a line is about.
        case primary
        /// text-secondary: boards, times, the columns' titles, and what a section leaves out.
        case secondary
        /// A chip's: the words in its tone on its soft ground, as a page draws a chip. A session's
        /// state, and what a line waiting on the person is.
        case chip(PageTone)
        /// The warning tone on the panel's own ground: an expired grant, what a session waits for.
        case warning
    }

    /// One cell of a line, in its column.
    public struct Cell: Equatable, Sendable {
        /// Its words, cut to its width with '…' last where they ran over.
        public let text: String
        /// How many characters wide its column is.
        public let width: Int
        public let ink: Ink
    }

    /// A column of the sessions' table, in the order the table shows them.
    public enum Column: CaseIterable, Sendable {
        case board, agent, engine, task, state, grant, waiting

        /// Its title, over it.
        public var title: String {
            switch self {
            case .board: "Board"
            case .agent: "Agent"
            case .engine: "Engine"
            case .task: "Task"
            case .state: "State"
            case .grant: "Grant left"
            case .waiting: "Waiting for"
            }
        }

        /// How it is drawn: whole or not at all, its state, task and grant, or, a board's name and
        /// an agent's, cut where there is no room for the whole, in the middle, so that a long
        /// one keeps its end: the repo, or the task a worktree is named for. While one board is
        /// paired, every row names it: its column is whole or not at all, and needed least.
        func span(several: Bool) -> Span {
            switch self {
            case .board: several ? .cut(least: 10, most: 32, keepingEnd: true) : .whole(32)
            case .agent: .cut(least: 10, most: 28, keepingEnd: true)
            case .engine: .whole(14)
            case .task: .whole(12)
            case .state: .whole(20)
            case .grant: .whole(16)
            case .waiting: .whole(26)
            }
        }
    }

    /// How a column is drawn: its words whole, at most `most` characters, or not at all; or cut
    /// where there is no room for them, to no fewer than `least`.
    struct Span {
        /// The fewest characters a column that cuts its words is drawn in, or its widest words
        /// where they are shorter. Nil for a column drawn whole.
        let least: Int?
        /// The most it grows to, however long its words.
        let most: Int
        /// Whether words cut keep their end, cut in the middle, rather than their start.
        let keepsEnd: Bool

        static func whole(_ most: Int) -> Span {
            Span(least: nil, most: most, keepsEnd: false)
        }

        static func cut(least: Int, most: Int, keepingEnd: Bool = false) -> Span {
            Span(least: least, most: most, keepsEnd: keepingEnd)
        }
    }

    /// A column the table has room for, and how many characters wide it is.
    public struct ColumnWidth: Equatable, Sendable {
        public let column: Column
        public let width: Int
    }

    /// What has the window's focus in the Terminal: a line, by what it is, never by the place it
    /// opens, which several lines can share; or the cc> line.
    public enum Stop: Hashable, Sendable {
        /// A pending access request, or a task In Review, above the table.
        case waiting(WorldItem.Key)
        /// A question (CC-67), above the table: a session the person started, or the app did,
        /// that waits on them.
        case waitingSession(WorldSession.Key)
        /// A session's row in the table.
        case session(WorldSession.Key)
        /// An event, below the table.
        case event(WorldEvent.Key)
        /// The cc> line.
        case command
    }

    /// An arrow key.
    public enum Move: Sendable {
        case up, down, left, right
    }

    /// A line a person presses: something that waits on them, a session, or an event. Its cells
    /// lie in its section's columns. Pressed, or with Return, it opens its place; its letters
    /// open its task's page and its board's pages.
    public struct Line: Equatable, Sendable, Identifiable {
        public let stop: Stop
        public let cells: [Cell]
        /// What VoiceOver reads: the words the room, the sessions page or the notifications say
        /// for the same thing.
        public let voiceOver: String
        /// Its words whole, every column's, those cut and those left out, for the pointer.
        public let help: String
        public let place: Place
        /// The board it is on, whose pages b, r and s open.
        public let board: BoardName
        /// The task it names, whose page t opens: nil for a session on a branch that binds no task,
        /// a Lead among them, and for its question.
        public let task: String?

        /// What pressing it emits.
        public var intent: WorldIntent { .open(place) }
        public var id: Stop { stop }
    }

    /// A line that only reads: what stands in a section's lines' place, or what it leaves out.
    public struct Note: Equatable, Sendable {
        public let text: String
        public let ink: Ink
        /// Whether it says something is being read, which the view marks busy.
        public let isBusy: Bool

        public init(text: String, ink: Ink = .secondary, isBusy: Bool = false) {
            self.text = text
            self.ink = ink
            self.isBusy = isBusy
        }
    }

    /// A part of the grid: its title and how many it holds, its lines, and its notes.
    public struct Section: Equatable, Sendable {
        /// 'Waiting on you'.
        public let title: String
        /// How many it holds, those it lists and those it does not: '7'. Nil while it holds none.
        public let count: String?
        public let lines: [Line]
        /// What stands in the lines' place while there are none.
        public let empty: Note?
        /// What it says after its lines: how many it leaves out.
        public let more: Note?

        /// What VoiceOver calls it: its title, and how many.
        public var voiceOver: String { count.map { "\(title), \($0)" } ?? title }
    }

    /// A key of the Terminal's, as the table's footer lists it.
    public enum Key: CaseIterable, Sendable {
        /// The up and down arrows: to the line before or after.
        case move
        /// Return: the line's place.
        case open
        /// The task's page.
        case task
        /// The board's Board page.
        case board
        /// The board's access requests.
        case requests
        /// The board's agent sessions.
        case sessions
        /// To the cc> line.
        case command

        /// What the footer shows for it: '↑↓', '⏎', 't'.
        public var label: String {
            switch self {
            case .move: "↑↓"
            case .open: "⏎"
            default: letter.map { String($0) } ?? ""
            }
        }

        /// What it does, after its label in the footer.
        public var action: String {
            switch self {
            case .move: "move"
            case .open: "open"
            case .task: "task"
            case .board: "board"
            case .requests: "requests"
            case .sessions: "sessions"
            case .command: TerminalCommand.prompt
            }
        }

        /// What VoiceOver reads for it.
        public var voiceOver: String {
            switch self {
            case .move: "Up and down arrows move from line to line"
            case .open: "Return opens the line"
            case .task: "t opens its task"
            case .board: "b opens its board's Board page"
            case .requests: "r opens its board's access requests"
            case .sessions: "s opens its board's agent sessions"
            case .command: "c goes to the command line"
            }
        }

        /// What VoiceOver offers it as on a line, among the line's actions: 'Open its task'. Nil
        /// for the arrows, Return and c, which VoiceOver's own keys do.
        public var actionName: String? {
            switch self {
            case .move, .open, .command: nil
            case .task: "Open its task"
            case .board: "Open its board's Board page"
            case .requests: "Open its board's access requests"
            case .sessions: "Open its board's agent sessions"
            }
        }

        /// The letter a person presses for it, on a line that has focus. Nil for the arrows and
        /// Return, which reach every control of the window already.
        public var letter: Character? {
            switch self {
            case .move, .open: nil
            case .task: "t"
            case .board: "b"
            case .requests: "r"
            case .sessions: "s"
            case .command: "c"
            }
        }
    }

    // MARK: - What it holds

    /// How many characters it was laid out across.
    public let cells: Int
    /// The top bar: what waits on the person across every board, as the world sums it up, as
    /// the Island counts it, the questions of the sessions the person started among it (CC-67):
    /// '7 waiting'.
    public let summary: String
    /// '2 requests · 5 in review', with '2 questions' after them while questions wait. Nil while
    /// nothing waits.
    public let parts: String?
    /// What VoiceOver reads for the summary: '7 waiting, 2 requests, 5 in review'.
    public let summaryVoiceOver: String
    /// The sessions in a few words, beside the summary: '6 sessions running · 1 needs you', what
    /// needs the person being the questions the top bar counts (CC-67). Nil while they are not
    /// read.
    public let running: String?
    /// What waits on the person, first, as the top bar counts it: the pending access requests,
    /// then the questions of the sessions the person started (CC-67) in the room's words, then
    /// the tasks In Review. A Lead's session that waits is no question: it waits in the table.
    public let waiting: Section
    /// The sessions' table: a row for each session.
    public let sessions: Section
    /// The columns the table has room for, in order, with their widths.
    public let columns: [ColumnWidth]
    /// The columns' titles, over the table.
    public let header: [Cell]
    /// The keys, in the table's footer.
    public let keys: [Key]
    /// The latest events, newest first.
    public let events: Section

    // MARK: - Words

    /// What waits on the person, over its lines.
    public static let waitingTitle = "Waiting on you"
    /// The table, over its titles.
    public static let sessionsTitle = "Sessions"
    /// The events, over their lines.
    public static let eventsTitle = "Latest events"
    /// What VoiceOver calls the footer, before its keys.
    public static let keysTitle = "Keys"
    /// The most things waiting it lists: it counts the rest.
    public static let waitingShown = 8
    /// The most events it lists: it counts the rest.
    public static let eventsShown = 5
    /// The fewest characters it lays out across: a panel narrower than this cuts the grid.
    public static let leastCells = 40
    /// The characters between two columns.
    public static let gap = 2

    /// What a line waiting on the person is, in its first column.
    public static func kind(of stop: Stop) -> String {
        switch stop {
        case .waiting(let key): key.kind == .request ? "Request" : "Review"
        case .waitingSession: "Session"
        case .session, .event, .command: ""
        }
    }

    /// The footer's words for VoiceOver: 'Keys: Up and down arrows move from line to line, …'.
    public var keysVoiceOver: String {
        Self.voiceOver(of: keys)
    }

    /// A footer's words for VoiceOver, with `keys` in it: the footer of a Mac whose SwiftUI
    /// gives a control no letter pressed lists the arrows and Return alone.
    public static func voiceOver(of keys: [Key]) -> String {
        "\(keysTitle): \(keys.map(\.voiceOver).joined(separator: ", "))"
    }

    // MARK: - Laying it out

    /// The Terminal of `screen`, `cells` characters across: no fewer than ``leastCells``.
    public init(_ screen: WorldScreen, cells: Int) {
        let cells = max(cells, Self.leastCells)
        let several = screen.boards.count > 1
        self.cells = cells
        summary = screen.waiting.count ?? screen.waiting.voiceOver
        parts = screen.waiting.parts
        summaryVoiceOver = screen.waiting.voiceOver
        running = Self.running(screen.sessions, questions: screen.waiting.questions.count, locale: screen.locale)
        waiting = Self.waiting(screen, cells: cells, several: several)
        let table = Self.table(screen.sessions, cells: cells, several: several, locale: screen.locale)
        sessions = table.section
        columns = table.columns
        header = table.columns.map { Cell(text: Self.cut($0.column.title, to: $0.width), width: $0.width, ink: .secondary) }
        keys = Key.allCases
        events = Self.events(screen.events, cells: cells, several: several, locale: screen.locale)
    }

    /// '6 sessions running · 1 needs you', or nil while the sessions are not read: while the
    /// core does not run, or has not reported them. What needs the person is the `questions`
    /// (CC-67), as the top bar and the Island count them: a Lead's session that waits is none.
    static func running(_ sessions: WorldSessions, questions: Int, locale: Locale) -> String? {
        if let line = sessions.line, line.isReading || line.tone != nil { return nil }
        let running = sessions.rows.filter(\.isRunning).count
        let count =
            switch running {
            case 0: "No sessions"
            case 1: "1 session"
            default: "\(number(running, locale)) sessions"
            }
        guard questions > 0 else { return "\(count) running" }
        return "\(count) running · \(number(questions, locale)) \(questions == 1 ? "needs" : "need") you"
    }

    /// What waits on the person, as the top bar and the Island count it: the requests, the
    /// questions of the sessions the person started (CC-67), then the tasks In Review, at most
    /// ``waitingShown``, and how many more wait, those the boards' views left out among them. A
    /// question is the room's row for it, its words, VoiceOver's and its place, the session's, in
    /// the room's order. A Lead's session that waits is none: the table lists it, with its state
    /// and what it waits for, as its sessions page does.
    static func waiting(_ screen: WorldScreen, cells: Int, several: Bool) -> Section {
        typealias Entry = (
            stop: Stop, ink: PageTone, board: BoardName, task: String?, what: String, when: String, voiceOver: String, place: Place
        )
        let item = { (item: WorldItem) -> Entry in
            (.waiting(item.key), item.kind == .request ? .warning : .info, item.board, item.task, item.title, item.detail ?? "",
             item.voiceOver, item.place)
        }
        // A question's line is its session's, and names the session's task, which t opens: none
        // for a session on a branch that binds no task.
        let tasks = Dictionary(screen.sessions.rows.map { ($0.key, $0.task) }, uniquingKeysWith: { first, _ in first })
        let question = { (item: WorldItem) -> Entry in
            let key = WorldSession.Key(board: item.board, id: item.key.id)
            return (
                .waitingSession(key), .warning, item.board, tasks[key] ?? nil, item.title, item.detail ?? "", item.voiceOver, item.place
            )
        }
        let entries = screen.waiting.requests.map(item) + screen.waiting.questions.map(question) + screen.waiting.review.map(item)
        let shown = Array(entries.prefix(waitingShown))
        // What the boards' views left out, which the top bar counts and no list names: the count
        // is the top bar's.
        let unheld = max(screen.waiting.total - entries.count, 0)
        let unlisted = entries.count - shown.count + unheld
        let total = entries.count + unheld
        // Kind, board, task, what, when.
        let texts = shown.map { entry in
            [kind(of: entry.stop), entry.board.description, entry.task ?? SessionsPresenter.noTask, entry.what, entry.when]
        }
        // The board is needed least while one board is paired: every line names it.
        let need = several ? [3, 0, 2, 1, 4] : [3, 0, 2, 4, 1]
        let spans: [Span] = [
            .whole(7), several ? .cut(least: 10, most: 32, keepingEnd: true) : .whole(32), .whole(12), .cut(least: 12, most: 80),
            .whole(20),
        ]
        let widths = fit(texts, spans: spans, need: need, cells: cells)
        let lines = zip(shown, texts).map { entry, texts in
            Line(
                stop: entry.stop,
                cells: lay(texts, widths: widths, spans: spans, inks: [.chip(entry.ink), .secondary, .primary, .primary, .secondary]),
                voiceOver: entry.voiceOver, help: help(texts), place: entry.place, board: entry.board, task: entry.task)
        }
        return Section(
            title: waitingTitle, count: total > 0 ? number(total, screen.locale) : nil, lines: lines,
            empty: entries.isEmpty && unheld == 0 ? Note(text: screen.waiting.voiceOver) : nil,
            more: unlisted > 0 ? Note(text: more(unlisted, screen.locale)) : nil)
    }

    /// The sessions' table: its columns, as many as there is room for, and a row for each session.
    static func table(_ sessions: WorldSessions, cells: Int, several: Bool, locale: Locale)
        -> (section: Section, columns: [ColumnWidth])
    {
        let order = Column.allCases
        let texts = sessions.rows.map { session in order.map { text(of: session, in: $0) } }
        let need: [Column] =
            several
            ? [.agent, .state, .task, .board, .waiting, .grant, .engine] : [.agent, .state, .task, .waiting, .grant, .engine, .board]
        let titled = [order.map(\.title)] + texts
        let spans = order.map { $0.span(several: several) }
        let found = fit(titled, spans: spans, need: need.compactMap { order.firstIndex(of: $0) }, cells: cells)
        let lines = zip(sessions.rows, texts).map { session, texts in
            Line(
                stop: .session(session.key), cells: lay(texts, widths: found, spans: spans, inks: order.map { ink(of: session, in: $0) }),
                voiceOver: session.voiceOver, help: help(texts), place: session.place, board: session.board, task: session.task)
        }
        let columns = zip(order, found).compactMap { column, width in width.map { ColumnWidth(column: column, width: $0) } }
        let empty = sessions.line.map { line in
            Note(text: line.text, ink: line.tone == .warning ? .warning : .secondary, isBusy: line.isReading)
        }
        let section = Section(
            title: sessionsTitle, count: sessions.rows.isEmpty ? nil : number(sessions.rows.count, locale), lines: lines, empty: empty,
            more: sessions.more.map { Note(text: $0) })
        return (section, columns)
    }

    /// A session's words in a column of the table.
    static func text(of session: WorldSession, in column: Column) -> String {
        switch column {
        case .board: session.board.description
        case .agent: session.agent
        case .engine: session.engine
        case .task: session.task ?? SessionsPresenter.noTask
        case .state: session.lasted.map { "\(session.state.text) \($0)" } ?? session.state.text
        case .grant: session.grant ?? ""
        case .waiting: session.waitingFor ?? ""
        }
    }

    /// The colour of a session's words in a column: its state on its chip, an expired grant and
    /// what it waits for in the warning tone.
    static func ink(of session: WorldSession, in column: Column) -> Ink {
        switch column {
        case .agent: .primary
        case .task: session.task == nil ? .secondary : .primary
        case .board, .engine: .secondary
        case .state: session.state.tone == .neutral ? .secondary : .chip(session.state.tone)
        case .grant: session.grantTone == .warning ? .warning : .secondary
        case .waiting: .warning
        }
    }

    /// The latest events, at most ``eventsShown``, and how many more the boards' views hold or
    /// no longer hold.
    static func events(_ events: WorldEvents, cells: Int, several: Bool, locale: Locale) -> Section {
        let shown = Array(events.rows.prefix(eventsShown))
        let unlisted = events.rows.count - shown.count + events.leftOut
        // When, board, what, the task's title or the decision's zone.
        let texts = shown.map { [$0.ago ?? "", $0.board.description, $0.title, $0.detail] }
        let need = several ? [2, 0, 1, 3] : [2, 0, 3, 1]
        let spans: [Span] = [
            .whole(16), several ? .cut(least: 10, most: 32, keepingEnd: true) : .whole(32), .whole(40), .cut(least: 8, most: 80),
        ]
        let widths = fit(texts, spans: spans, need: need, cells: cells)
        let lines = zip(shown, texts).map { event, texts in
            Line(
                stop: .event(event.key),
                cells: lay(texts, widths: widths, spans: spans, inks: [.secondary, .secondary, .primary, .secondary]),
                voiceOver: event.voiceOver, help: help(texts), place: event.place, board: event.board, task: event.task)
        }
        let total = events.rows.count + events.leftOut
        return Section(
            title: eventsTitle, count: total > 0 ? number(total, locale) : nil, lines: lines,
            empty: events.empty.map { Note(text: $0) }, more: unlisted > 0 ? Note(text: more(unlisted, locale)) : nil)
    }

    /// '12 more not listed here', as the worlds count what they leave out (CC-55).
    static func more(_ count: Int, _ locale: Locale) -> String {
        "\(number(count, locale)) more not listed here"
    }

    // MARK: - The grid

    /// The widths of columns whose words are `texts`, a row of them a line, in `cells`
    /// characters, ``gap`` apart. A column drawn whole takes its widest words, at most its span's
    /// most; one that cuts its words takes at least its span's least. The columns least needed,
    /// the last of `need` first, are left out until the rest fit; then the room left goes to the
    /// columns that cut their words, the most needed first, each as far as its widest words. Nil
    /// for a column left out.
    static func fit(_ texts: [[String]], spans: [Span], need: [Int], cells: Int) -> [Int?] {
        let widest = spans.indices.map { column in
            max(min(texts.map { $0.indices.contains(column) ? $0[column].count : 0 }.max() ?? 0, spans[column].most), 1)
        }
        let narrowest = spans.indices.map { column in spans[column].least.map { min($0, widest[column]) } ?? widest[column] }
        func room(_ columns: [Int]) -> Int {
            columns.map { narrowest[$0] }.reduce(0, +) + gap * max(columns.count - 1, 0)
        }
        var shown = need
        while shown.count > 1, room(shown) > cells { shown.removeLast() }
        var widths = [Int?](repeating: nil, count: spans.count)
        for column in shown { widths[column] = narrowest[column] }
        var spare = cells - room(shown)
        if spare < 0, let only = shown.first {
            widths[only] = max(cells, 1)
            spare = 0
        }
        for column in shown where spans[column].least != nil {
            let grow = min(max(widest[column] - (widths[column] ?? 0), 0), spare)
            widths[column] = (widths[column] ?? 0) + grow
            spare -= grow
        }
        return widths
    }

    /// A line's words whole, for the pointer: every column's that has any, a dot between.
    static func help(_ texts: [String]) -> String {
        texts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// A line's cells: its words in each column there is room for, cut to the column's width.
    static func lay(_ texts: [String], widths: [Int?], spans: [Span], inks: [Ink]) -> [Cell] {
        texts.indices.compactMap { column in
            guard let width = widths[column] else { return nil }
            return Cell(text: cut(texts[column], to: width, keepingEnd: spans[column].keepsEnd), width: width, ink: inks[column])
        }
    }

    /// Words cut to `width` characters where they run over: '…' last, or, keeping their end,
    /// in the middle.
    static func cut(_ text: String, to width: Int, keepingEnd: Bool = false) -> String {
        guard text.count > width else { return text }
        guard width > 1 else { return width == 1 ? "…" : "" }
        guard keepingEnd, width > 2 else { return String(text.prefix(width - 1)) + "…" }
        let end = (width - 1) / 2
        return String(text.prefix(width - 1 - end)) + "…" + String(text.suffix(end))
    }

    /// A count in `locale`, as the room writes it: 1,470 in English.
    static func number(_ value: Int, _ locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    // MARK: - The keyboard

    /// Every line, in the order VoiceOver reads them and the arrow keys take them: what waits,
    /// the sessions, the events.
    public var lines: [Line] {
        waiting.lines + sessions.lines + events.lines
    }

    /// Every control, in the order Tab reaches them: the lines, then the cc> line.
    public var stops: [Stop] {
        lines.map(\.stop) + [.command]
    }

    /// The line a stop is, if it is one.
    public func line(_ stop: Stop) -> Line? {
        lines.first { $0.stop == stop }
    }

    /// Where an arrow key takes focus from a line: up and down to the line before or after it,
    /// from one section into the next. Nil at either end, for left and right, and from the cc>
    /// line, whose arrows move in what is typed.
    public func stop(from stop: Stop, moving move: Move) -> Stop? {
        let lines = lines.map(\.stop)
        guard let at = lines.firstIndex(of: stop) else { return nil }
        switch move {
        case .left, .right: return nil
        case .up: return at > 0 ? lines[at - 1] : nil
        case .down: return at + 1 < lines.count ? lines[at + 1] : nil
        }
    }

    /// The key a press is, on a line that has focus: one of the footer's letters, in either case,
    /// as Shift or Caps Lock gives it, with neither Command, Control nor Option held. Nil for any
    /// other press, which goes on to whatever else takes it.
    public static func key(pressed characters: String, holdingCommandControlOrOption held: Bool) -> Key? {
        guard !held, characters.count == 1, let letter = characters.lowercased().first else { return nil }
        return Key.allCases.first { $0.letter == letter }
    }

    /// What a key does on a line: the intent it emits. Nil where it emits none: the arrows and c,
    /// which move focus, t on a session that names no task, and any key off a line.
    public func intent(for key: Key, on stop: Stop) -> WorldIntent? {
        guard let line = line(stop) else { return nil }
        switch key {
        case .move, .command: return nil
        case .open: return line.intent
        case .task: return line.task.map { .open(.task(line.board, $0)) }
        case .board: return .open(.board(line.board))
        case .requests: return .open(.requests(line.board))
        case .sessions: return .open(.sessions(line.board))
        }
    }

    /// What VoiceOver offers on a line besides pressing it: each letter's page, by the letter's
    /// action name, where the letter opens one there. On every Mac, letters or none.
    public func actions(on stop: Stop) -> [Action] {
        Key.allCases.compactMap { key in
            guard let name = key.actionName, let intent = intent(for: key, on: stop) else { return nil }
            return Action(name: name, intent: intent)
        }
    }

    /// One of VoiceOver's actions on a line: its name, and what it emits.
    public struct Action: Equatable, Sendable, Identifiable {
        public let name: String
        public let intent: WorldIntent
        public var id: String { name }
    }

    /// The line that takes focus again as Back closes a page a line opened: the first that opens
    /// `place` pressed, or else the first whose letter opens it.
    public func stop(returningTo place: Place) -> Stop? {
        if let line = lines.first(where: { $0.place == place }) { return line.stop }
        return lines.first { line in Key.allCases.contains { intent(for: $0, on: line.stop) == .open(place) } }?.stop
    }
}
