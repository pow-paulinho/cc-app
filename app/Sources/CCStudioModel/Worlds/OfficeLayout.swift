import CCBoardView
import Foundation

/// The Office (CC-55): every paired board as a room on one floor, the board the person chose
/// first, and along the floor's foot the person's own office, for what waits on them across
/// every board. A room has a wall, with the door and the sign on it, which says the board's
/// name and whether its last read worked, and its counts beside it; and a floor, with a desk
/// for each task In Progress, a figure at work at it, the task on its plate, and a speech bubble
/// while a request of that task waits on the person; and a tray for its tasks In Review.
///
/// It decides where each of them lies within the size the window gives it, for any number of
/// boards and tasks, and counts what it leaves out, as the room caps its rows: a floor that
/// cannot hold every desk, or a tray every task In Review, says in its last place how many more
/// there are, and opens the board's Board page, which lists them; a floor that cannot hold
/// every board says how many more the sidebar holds. Every word, VoiceOver label and place is
/// ``WorldPresenter``'s, the room's own for the same row, and what the Office counts it words as
/// the room does. The view draws it and decides nothing.
///
/// Its unit is the step, the design system's 4-point grid (space-1): the view gives the size in
/// steps and draws a frame `n` steps long `n` space-1s long, so that everything lies on the
/// grid. It names no point, no colour and no font, and reads no clock: the same screen at the
/// same size lays out the same, on Linux as on the Mac.
public struct OfficeLayout: Equatable, Sendable {
    /// The scene's size: the room's place in the window.
    public let size: Size
    /// The boards' rooms, in reading order: the board chosen first, then the others in the
    /// sidebar's order, as many as the floor holds.
    public let rooms: [Room]
    /// How many more boards there are than the floor holds, in the floor's last place. Nil while
    /// every board has its room.
    public let boardsLeftOut: LeftOut?
    /// The person's own office.
    public let own: Own

    /// Lays `screen` out on a floor of `size`.
    public init(_ screen: WorldScreen, size: Size) {
        self.size = size
        let inner = Frame(x: 0, y: 0, width: size.width, height: size.height).inset(Self.margin)
        let ownHeight = min(Self.ownHeight, inner.height)
        let ownFrame = Frame(x: inner.x, y: inner.maxY - ownHeight, width: inner.width, height: ownHeight)
        let area = Frame(x: inner.x, y: inner.y, width: inner.width, height: ownFrame.y - Self.gap - inner.y)
        let boards = Self.order(screen)
        let floor = Self.plan(boards.count, in: area)
        rooms = zip(boards, floor.cells.prefix(floor.rooms)).map { board, cell in
            Self.room(board, in: cell, locale: screen.locale)
        }
        let leftOut = boards.count - floor.rooms
        if leftOut > 0, let cell = floor.cells.last {
            boardsLeftOut = Self.boardsLeftOut(leftOut, in: cell, locale: screen.locale)
        } else {
            boardsLeftOut = nil
        }
        own = Self.own(screen, in: ownFrame)
    }

    /// Every control, in reading order: room by room, the sign, then each desk and its bubble,
    /// what the desks leave out, the tray's papers and what the tray leaves out; then the papers
    /// in the person's own office. Each opens its place, with the room's words for it.
    public var controls: [Control] {
        rooms.flatMap(\.controls) + own.controls
    }

    /// The control that opens `place`, the first in reading order: where focus goes back as
    /// Back shows the Office again after the page it opened.
    public func spot(opening place: Place?) -> OfficeSpot? {
        guard let place else { return nil }
        return controls.first { $0.place == place }?.spot
    }

    // MARK: - Geometry

    /// A size, in steps.
    public struct Size: Hashable, Sendable {
        public let width: Int
        public let height: Int

        public init(width: Int, height: Int) {
            self.width = max(0, width)
            self.height = max(0, height)
        }
    }

    /// A rectangle on the floor, in steps from the scene's top left corner.
    public struct Frame: Hashable, Sendable {
        public let x: Int
        public let y: Int
        public let width: Int
        public let height: Int

        public init(x: Int, y: Int, width: Int, height: Int) {
            self.x = x
            self.y = y
            self.width = max(0, width)
            self.height = max(0, height)
        }

        public var maxX: Int { x + width }
        public var maxY: Int { y + height }

        /// Whether `other` lies wholly inside it.
        public func contains(_ other: Frame) -> Bool {
            other.x >= x && other.y >= y && other.maxX <= maxX && other.maxY <= maxY
        }

        /// Whether the two share any of their area.
        public func overlaps(_ other: Frame) -> Bool {
            x < other.maxX && other.x < maxX && y < other.maxY && other.y < maxY
        }

        /// The frame less `steps` on each side.
        func inset(_ steps: Int) -> Frame {
            Frame(x: x + steps, y: y + steps, width: width - 2 * steps, height: height - 2 * steps)
        }
    }

    // MARK: - What it lays out

    /// A board's room.
    public struct Room: Equatable, Sendable, Identifiable {
        /// The board, in its room's words.
        public let board: WorldBoard
        public let frame: Frame
        /// The wall along its top: the door, the sign and the counts.
        public let wall: Frame
        /// The floor under it: the desks and the tray.
        public let floor: Frame
        public let door: Frame
        public let sign: Sign
        /// The board's counts on the wall. Nil until they are read, and once the board's key
        /// stopped working.
        public let counts: Counts?
        /// A desk for each task In Progress the floor holds, in the room's order, row by row.
        public let desks: [Desk]
        /// The floor's last place, while the board has more tasks In Progress than it holds: the
        /// last seat, or a line under the desks.
        public let deskMore: More?
        /// The room's words where there is no desk: that no task is In Progress, or, while the
        /// room shows no list, that the board is read for the first time, or why it is not.
        public let floorText: FloorText?
        /// The tray for the tasks In Review. Nil while the room shows no list of what waits.
        public let tray: Tray?

        public var id: BoardName { board.board }

        /// The room's controls, in reading order.
        public var controls: [Control] {
            var controls: [Control] = []
            if let place = sign.place {
                controls.append(Control(spot: .sign(id), frame: sign.frame, voiceOver: sign.voiceOver, place: place))
            }
            for desk in desks {
                controls.append(Control(spot: .desk(desk.id), frame: desk.frame, voiceOver: desk.item.voiceOver, place: desk.item.place))
                if let bubble = desk.bubble {
                    controls.append(
                        Control(
                            spot: .bubble(desk.id), frame: bubble.frame, voiceOver: bubble.requests.voiceOver,
                            place: bubble.requests.place))
                }
            }
            if let more = deskMore {
                controls.append(Control(spot: more.spot, frame: more.frame, voiceOver: more.row.voiceOver, place: more.row.place))
            }
            if let tray {
                for paper in tray.papers {
                    controls.append(
                        Control(spot: .paper(paper.id), frame: paper.frame, voiceOver: paper.item.voiceOver, place: paper.item.place))
                }
                if let more = tray.more {
                    controls.append(Control(spot: more.spot, frame: more.frame, voiceOver: more.row.voiceOver, place: more.row.place))
                }
            }
            return controls
        }
    }

    /// Whether a board's last read worked, as its sign says it.
    public enum SignState: Equatable, Sendable {
        /// It did.
        case worked
        /// Nothing has been read of the board yet.
        case notRead
        /// It did not, in the room's tone for its line.
        case failed(StudioTone)
    }

    /// The sign on a room's door: the board's name and whether its last read worked. Pressed,
    /// it opens the board's Board page, as the room's Board row does.
    public struct Sign: Equatable, Sendable {
        public let frame: Frame
        /// `tenant/repo`.
        public let name: String
        /// 'Updated 12 s ago' or 'Not read yet', as the room's top bar says it; once a read did
        /// not work, the room's line, and 'Not paired any more' once the key stopped working.
        public let status: String
        public let state: SignState
        /// The board's row, its read in the room's words, and the room's Board row.
        public let voiceOver: String
        /// The Board page. Nil once the board's key stopped working: the sign opens nothing.
        public let place: Place?
    }

    /// A board's counts on its room's wall.
    public struct Counts: Equatable, Sendable {
        public let frame: Frame
        /// Triage, Todo, In Progress, In Review and Done, as the room counts them, with what
        /// VoiceOver reads for them.
        public let row: CountsRow
        /// The counts as one line, '0 Triage · 4 Todo · 3 In Progress · 2 In Review · 12 Done',
        /// each count kept whole where the line wraps.
        public let text: String
    }

    /// A desk on a room's floor: a task In Progress, at work.
    public struct Desk: Equatable, Sendable, Identifiable {
        /// The task: its id, title and grant, and the room's words and place for its row.
        public let item: WorldItem
        /// The whole desk, the figure and the plate: the control that opens the task's page.
        public let frame: Frame
        /// The figure at work, behind the desk: the task, never a session or an agent.
        public let figure: Frame
        public let desk: Frame
        /// The plate under the desk: the task's id, its title and the time its grant has left.
        public let plate: Frame
        /// The speech bubble, while a request of the task waits on the person.
        public let bubble: Bubble?

        public var id: WorldItem.Key { item.key }
    }

    /// The speech bubble over a figure whose task has a request waiting on the person's
    /// decision: pressed, it opens the board's access requests.
    public struct Bubble: Equatable, Sendable {
        public let frame: Frame
        /// '1 access request', the room's row for the task's requests that wait.
        public let requests: LinkRow
    }

    /// The last place of a floor or a tray that cannot hold the rest of a board's tasks: how
    /// many more there are, which opens the board's Board page, where they all are.
    public struct More: Equatable, Sendable {
        public let frame: Frame
        /// An empty desk, in the floor's last seat; none on the line under the desks, nor in the
        /// tray.
        public let desk: Frame?
        /// Where its words are.
        public let label: Frame
        public let board: BoardName
        public let list: BoardView.GrowingList
        /// How many tasks of the list neither the board's view nor the Office lists.
        public let count: Int
        /// '24 more not listed here', in the room's words for its own: the Board page.
        public let row: LinkRow
        /// '24 more', where the place is short.
        public let short: String

        public var spot: OfficeSpot { .more(board, list) }
    }

    /// The room's words on its floor, where it has no desk.
    public struct FloorText: Equatable, Sendable {
        public let frame: Frame
        public let text: String
        /// The tone of the room's line, when the words are its line.
        public let tone: StudioTone?
    }

    /// A room's tray for its tasks In Review.
    public struct Tray: Equatable, Sendable {
        public let frame: Frame
        /// 'In Review' on the tray, where it is wide enough for the words, or else its mark.
        public let label: Frame
        public let title: String?
        /// A paper for each task In Review the tray holds, in the room's order.
        public let papers: [Paper]
        /// The tray's last place, while the board has more tasks In Review than it holds.
        public let more: More?
    }

    /// A paper in a tray, or in the person's own office: a task In Review, a request, or a
    /// session's question (CC-67).
    public struct Paper: Equatable, Sendable, Identifiable {
        public let item: WorldItem
        public let frame: Frame
        /// What it says under the id, in the person's own office: the board's repo.
        public let caption: String?

        public var id: WorldItem.Key { item.key }
    }

    /// How many of something the Office leaves out, where it has no place to open: more boards
    /// than the floor holds, or more waiting than the person's own office holds.
    public struct LeftOut: Equatable, Sendable {
        public let frame: Frame
        public let count: Int
        /// '4 more boards', or '6 more not listed here'.
        public let text: String
        /// What to do about it, where there is something to do: 'Choose one in the sidebar to
        /// show it here first.'
        public let detail: String?
        public let voiceOver: String
    }

    /// The person's own office, along the floor's foot: what waits on them across every board.
    public struct Own: Equatable, Sendable {
        public let frame: Frame
        public let wall: Frame
        public let floor: Frame
        /// 'Your office', then how many wait, on the wall.
        public let heading: Frame
        public let title: String
        /// '7 waiting', as the Island counts every board's, the questions of the sessions the
        /// person started among them (CC-67). Nil while nothing waits.
        public let count: String?
        /// '2 requests · 5 in review', with '2 questions' after them while questions wait. Nil
        /// while nothing waits.
        public let parts: String?
        /// 'Your office, 7 waiting, 2 requests, 5 in review'.
        public let voiceOver: String
        /// The person, at their desk.
        public let figure: Frame
        public let desk: Frame
        /// Where the papers lie: each pending request, then each question (CC-67), then each task
        /// In Review, board by board, as the room lists them.
        public let inbox: Frame
        public let papers: [Paper]
        /// The inbox's last place, while more waits than it holds.
        public let leftOut: LeftOut?
        /// What the inbox says while nothing in it: 'Nothing waiting', 'Not read yet'.
        public let empty: String?

        /// The office's controls, its papers, in reading order.
        public var controls: [Control] {
            papers.map { paper in
                Control(spot: .inbox(paper.id), frame: paper.frame, voiceOver: paper.item.voiceOver, place: paper.item.place)
            }
        }
    }

    /// A control of the Office: what keyboard focus and SwiftUI's identity know it by, where it
    /// lies, what VoiceOver reads for it, and the place it opens.
    public struct Control: Equatable, Sendable, Identifiable {
        public let spot: OfficeSpot
        public let frame: Frame
        public let voiceOver: String
        public let place: Place

        /// What pressing it emits.
        public var intent: WorldIntent { .open(place) }
        public var id: OfficeSpot { spot }
    }

    // MARK: - Words

    /// The person's own office, on its wall.
    public static let ownTitle = "Your office"
    /// The tray, where it is wide enough to say it.
    public static let trayTitle = "In Review"

    /// The last place of a floor or a tray, as the room words the tasks its board's view left
    /// out, for `count` of them: '24 more not listed here', which opens the board's Board page.
    /// The words of ``WorldPresenter``'s for the same count.
    static func more(_ count: Int, of list: BoardView.GrowingList, board: BoardName, locale: Locale) -> LinkRow {
        let number = Self.number(count, locale)
        let state = list == .inProgress ? "In Progress" : "In Review"
        return LinkRow(
            text: "\(number) more not listed here", voiceOver: "\(number) more \(state), not listed here. \(BoardPagePresenter.title)",
            place: .board(board))
    }

    /// A count in `locale`, as the room writes it: 1,470 in English.
    static func number(_ value: Int, _ locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    // MARK: - Measures, in steps

    /// Round the scene, and between its rooms: space-3.
    static let margin = 3
    static let gap = 3
    /// The person's own office: its wall over its floor.
    static let ownHeight = 24
    static let ownWall = 8
    /// The narrowest room: its sign beside its door, and a desk on its floor.
    static let roomWidth = 44
    /// From this width a room's counts hang beside its sign, on a low wall; under it, below the
    /// sign, on a high one.
    static let wideRoom = 120
    static let lowWall = 15
    static let highWall = 33
    /// The widest sign, on a low wall.
    static let signWidth = 60
    /// Inside a room's floor.
    static let pad = 2
    /// A desk with its figure, its plate and room for a bubble over it: the plate holds three
    /// lines of the small type.
    static let seatWidth = 36
    static let seatHeight = 33
    static let seatGap = 2
    /// The line under the desks that counts the rest: a line of the small type.
    static let moreHeight = 6
    /// The tray, along the floor's foot.
    static let trayHeight = 10
    static let paperWidth = 18
    static let paperGap = 1
    static let trayLabelWidth = 18
    /// From this width the tray says what it holds; under it, it shows its mark.
    static let trayTitleFrom = 60
    static let trayMoreWidth = 24
    /// A paper in the person's own office, and its last place.
    static let inboxPaperWidth = 24
    static let inboxGap = 1

    // MARK: - The floor

    /// The boards, the one chosen first, then the others in the sidebar's order.
    static func order(_ screen: WorldScreen) -> [WorldBoard] {
        let chosen = screen.boards.filter { $0.board == screen.focus }
        return chosen + screen.boards.filter { $0.board != screen.focus }
    }

    /// The floor's cells, in reading order, and how many of them are rooms: one for each of
    /// `count` boards where they fit; else as many as fit, the last of them saying how many more
    /// boards there are. Rows of rooms as tall as each other, the rooms of a row as wide as
    /// each other, an earlier row never holding more than a later one: the board chosen, first,
    /// has the largest room. Of the ways that fit, the one with the most desks, then the
    /// fewest rows.
    static func plan(_ count: Int, in area: Frame) -> (cells: [Frame], rooms: Int) {
        guard count > 0 else { return ([], 0) }
        if let cells = arrange(count, rooms: count, in: area) { return (cells, count) }
        for cells in stride(from: count, through: 2, by: -1) {
            if let frames = arrange(cells, rooms: cells - 1, in: area) { return (frames, cells - 1) }
        }
        // A floor smaller than the Studio's smallest window: the count of the boards alone.
        return ([area], 0)
    }

    /// The best way to lay `cells` out on `area`, the first `rooms` of them rooms that each hold
    /// a desk: nil where there is none.
    static func arrange(_ cells: Int, rooms: Int, in area: Frame) -> [Frame]? {
        var best: (frames: [Frame], desks: Int)?
        for rows in 1...cells {
            let frames = grid(cells, rows: rows, in: area)
            let held = frames.prefix(rooms).map { capacity(of: $0) }
            guard !held.contains(0) else { continue }
            let desks = held.reduce(0, +)
            if desks > best?.desks ?? 0 { best = (frames, desks) }
        }
        return best?.frames
    }

    /// `cells` in `rows`, the later rows holding the extra ones, each row's leftover steps
    /// going to its first cells.
    static func grid(_ cells: Int, rows: Int, in area: Frame) -> [Frame] {
        let fewer = cells / rows
        let longer = cells % rows
        let heights = share(area.height, into: rows)
        var frames: [Frame] = []
        var y = area.y
        for row in 0..<rows {
            let count = row < rows - longer ? fewer : fewer + 1
            var x = area.x
            for width in share(area.width, into: count) {
                frames.append(Frame(x: x, y: y, width: width, height: heights[row]))
                x += width + gap
            }
            y += heights[row] + gap
        }
        return frames
    }

    /// `length` in `parts` with a gap between each two, the leftover steps to the first parts.
    static func share(_ length: Int, into parts: Int) -> [Int] {
        guard parts > 0 else { return [] }
        let room = max(0, length - gap * (parts - 1))
        return (0..<parts).map { room / parts + ($0 < room % parts ? 1 : 0) }
    }

    /// How many desks a room of `frame` holds: none where it is narrower than its sign needs.
    static func capacity(of frame: Frame) -> Int {
        guard frame.width >= roomWidth else { return 0 }
        let grid = seats(in: deskArea(of: frame))
        return grid.columns * grid.rows
    }

    /// How many columns and rows of desks `area` holds.
    static func seats(in area: Frame) -> (columns: Int, rows: Int) {
        ((area.width + seatGap) / (seatWidth + seatGap), (area.height + seatGap) / (seatHeight + seatGap))
    }

    static func wallFrame(of frame: Frame) -> Frame {
        Frame(x: frame.x, y: frame.y, width: frame.width, height: min(frame.height, frame.width >= wideRoom ? lowWall : highWall))
    }

    static func floorFrame(of frame: Frame) -> Frame {
        let wall = wallFrame(of: frame)
        return Frame(x: frame.x, y: wall.maxY, width: frame.width, height: frame.maxY - wall.maxY)
    }

    static func trayFrame(of frame: Frame) -> Frame {
        let floor = floorFrame(of: frame)
        return Frame(x: floor.x + pad, y: floor.maxY - pad - trayHeight, width: floor.width - 2 * pad, height: trayHeight)
    }

    /// The floor above the tray, where the desks are.
    static func deskArea(of frame: Frame) -> Frame {
        let floor = floorFrame(of: frame)
        let tray = trayFrame(of: frame)
        return Frame(x: floor.x + pad, y: floor.y + pad, width: floor.width - 2 * pad, height: tray.y - seatGap - (floor.y + pad))
    }

    // MARK: - A room

    static func room(_ board: WorldBoard, in frame: Frame, locale: Locale) -> Room {
        let wall = wallFrame(of: frame)
        let floor = floorFrame(of: frame)
        let door: Frame
        let signFrame: Frame
        let countsFrame: Frame
        if frame.width >= wideRoom {
            // A low wall: the door, the sign beside it, and the counts beside the sign.
            let width = min(signWidth, (frame.width - 18) / 2)
            door = Frame(x: frame.x + 3, y: frame.y + 3, width: 8, height: wall.height - 3)
            signFrame = Frame(x: frame.x + 13, y: frame.y + 2, width: width, height: 11)
            countsFrame = Frame(x: signFrame.maxX + 2, y: frame.y + 2, width: frame.maxX - 3 - (signFrame.maxX + 2), height: 11)
        } else {
            // A high wall: the sign across it, and under it the door and the counts beside it.
            signFrame = Frame(x: frame.x + 3, y: frame.y + 2, width: frame.width - 6, height: 11)
            door = Frame(x: frame.x + 3, y: wall.maxY - 16, width: 8, height: 16)
            countsFrame = Frame(x: frame.x + 13, y: frame.y + 15, width: frame.width - 16, height: 16)
        }
        let working = layDesks(board, in: frame, locale: locale)
        return Room(
            board: board, frame: frame, wall: wall, floor: floor, door: door, sign: sign(board, in: signFrame),
            counts: board.counts.map { Counts(frame: countsFrame, row: $0, text: line($0)) }, desks: working.desks,
            deskMore: working.more, floorText: working.text, tray: layTray(board, in: frame, locale: locale))
    }

    /// The board's sign: its name and its read, in the room's words.
    static func sign(_ board: WorldBoard, in frame: Frame) -> Sign {
        // What the sign says, whether the read worked, and the read in the room's words.
        let words: (status: String, state: SignState, read: String) =
            switch board.read {
            case .current: (board.lastRead, .worked, board.lastRead)
            case .loading(let loading): (board.lastRead, .notRead, loading.text)
            case .notice(let notice): (notice.text, .failed(notice.tone), notice.text)
            case .notPaired(let notice): (board.row.notPaired ?? notice.text, .failed(notice.tone), notice.text)
            }
        let voiceOver = sentences([board.row.voiceOver, words.read, board.boardPage?.voiceOver].compactMap { $0 })
        return Sign(
            frame: frame, name: board.name, status: words.status, state: words.state, voiceOver: voiceOver, place: board.boardPage?.place)
    }

    /// `parts` read one after the other, each a sentence: a full stop after each that ends with
    /// none of its own, as the room's line does.
    static func sentences(_ parts: [String]) -> String {
        parts.enumerated().map { index, part in
            guard index < parts.count - 1 else { return part }
            return [".", "…", "?", "!"].contains { part.hasSuffix($0) } ? part : part + "."
        }.joined(separator: " ")
    }

    /// The counts as one line: each count's number before its name, a no-break space between
    /// and within them, so that a count is never cut in two where the line wraps.
    static func line(_ counts: CountsRow) -> String {
        counts.counts.map { count in
            "\(count.value) \(count.label)".replacingOccurrences(of: " ", with: noBreak)
        }.joined(separator: " · ")
    }

    static let noBreak = "\u{00A0}"

    /// The board's desks: one for each task In Progress the floor holds, its last place for the
    /// rest while there are more; or the room's words for an empty floor. The last place is a line
    /// under the desks where that leaves as many desks as an empty desk in the last seat would,
    /// and that seat where it leaves more: a floor of one seat keeps its desk while it can.
    static func layDesks(_ board: WorldBoard, in frame: Frame, locale: Locale) -> (desks: [Desk], more: More?, text: FloorText?) {
        let area = deskArea(of: frame)
        guard let working = board.working else {
            // The room shows no list of the board's tasks: the words of its read, on its floor.
            let floor = floorFrame(of: frame).inset(pad)
            switch board.read {
            case .current: return ([], nil, nil)
            case .loading(let loading): return ([], nil, FloorText(frame: floor, text: loading.text, tone: nil))
            case .notice(let notice), .notPaired(let notice):
                return ([], nil, FloorText(frame: floor, text: notice.text, tone: notice.tone))
            }
        }
        let full = seats(in: area)
        let cells = full.columns * full.rows
        if working.items.isEmpty, working.leftOut == 0 {
            return ([], nil, working.empty.map { FloorText(frame: area, text: $0, tone: nil) })
        }
        guard cells > 0 else { return ([], nil, nil) }
        let isShort = working.leftOut > 0 || working.items.count > cells
        guard isShort else {
            return (place(working.items, in: area, columns: full.columns), nil, nil)
        }
        // The desks over a line for the rest, or in every seat but the last, which holds it.
        let over = Frame(x: area.x, y: area.y, width: area.width, height: area.height - moreHeight - seatGap)
        let fewer = seats(in: over)
        let overLine = min(working.items.count, fewer.columns * fewer.rows)
        let beforeSeat = min(working.items.count, cells - 1)
        let onLine = overLine > 0 && overLine >= beforeSeat
        let placed = onLine ? overLine : beforeSeat
        let desks = place(Array(working.items.prefix(placed)), in: area, columns: onLine ? fewer.columns : full.columns)
        let count = working.items.count - placed + working.leftOut
        // The room's own words where the count is the view's, the same words for the Office's.
        let row =
            count == working.leftOut
            ? working.more ?? Self.more(count, of: .inProgress, board: board.board, locale: locale)
            : Self.more(count, of: .inProgress, board: board.board, locale: locale)
        let short = "\(number(count, locale)) more"
        if onLine {
            // As wide as the desks' columns, under the last row of them.
            let rows = (placed + fewer.columns - 1) / fewer.columns
            let width = fewer.columns * seatWidth + (fewer.columns - 1) * seatGap
            let line = Frame(
                x: area.x + (area.width - width) / 2, y: area.y + rows * (seatHeight + seatGap), width: width, height: moreHeight)
            let last = More(
                frame: line, desk: nil, label: line, board: board.board, list: .inProgress, count: count, row: row, short: short)
            return (desks, last, nil)
        }
        let cell = seat(placed, in: area, columns: full.columns)
        let last = More(
            frame: cell, desk: Frame(x: cell.x + 3, y: cell.y + 11, width: 30, height: 5),
            label: Frame(x: cell.x, y: cell.y + 17, width: seatWidth, height: 16), board: board.board, list: .inProgress, count: count,
            row: row, short: short)
        return (desks, last, nil)
    }

    /// A desk for each of `items`, seat by seat in `columns`, row by row from the top, the
    /// columns in the middle of `area`.
    static func place(_ items: [WorldItem], in area: Frame, columns: Int) -> [Desk] {
        items.enumerated().map { index, item in
            desk(item, at: seat(index, in: area, columns: columns))
        }
    }

    /// The seat at `index` of `columns` seats a row, in the middle of `area`.
    static func seat(_ index: Int, in area: Frame, columns: Int) -> Frame {
        let width = columns * seatWidth + (columns - 1) * seatGap
        let left = area.x + (area.width - width) / 2
        return Frame(
            x: left + index % columns * (seatWidth + seatGap), y: area.y + index / columns * (seatHeight + seatGap),
            width: seatWidth, height: seatHeight)
    }

    /// A task's desk at `seat`: the figure behind the desk, the plate under it, and room at the
    /// top for the speech bubble, to the figure's right.
    static func desk(_ item: WorldItem, at seat: Frame) -> Desk {
        Desk(
            item: item, frame: seat, figure: Frame(x: seat.x + 12, y: seat.y + 2, width: 12, height: 10),
            desk: Frame(x: seat.x + 3, y: seat.y + 11, width: 30, height: 5),
            plate: Frame(x: seat.x, y: seat.y + 17, width: seatWidth, height: 16),
            bubble: item.requests.map { Bubble(frame: Frame(x: seat.x + 25, y: seat.y, width: 11, height: 8), requests: $0) })
    }

    /// The board's tray: a paper for each task In Review it holds, its last place for the rest
    /// while there are more.
    static func layTray(_ board: WorldBoard, in frame: Frame, locale: Locale) -> Tray? {
        guard let waiting = board.waiting else { return nil }
        let tray = trayFrame(of: frame)
        let titled = tray.width >= trayTitleFrom
        let label =
            titled
            ? Frame(x: tray.x + 2, y: tray.y + 1, width: trayLabelWidth, height: 8) : Frame(x: tray.x + 2, y: tray.y + 3, width: 4, height: 4)
        let start = label.maxX + paperGap
        let room = tray.maxX - 2 - start
        let review = waiting.items.filter { $0.kind == .review }
        let fit = (room + paperGap) / (paperWidth + paperGap)
        let isShort = waiting.leftOut > 0 || review.count > fit
        let held = isShort ? max(0, (room - trayMoreWidth) / (paperWidth + paperGap)) : fit
        let placed = min(review.count, held)
        let papers = review.prefix(placed).enumerated().map { index, item in
            Paper(
                item: item, frame: Frame(x: start + index * (paperWidth + paperGap), y: tray.y + 1, width: paperWidth, height: 8),
                caption: nil)
        }
        var more: More?
        if isShort, room >= trayMoreWidth {
            let count = review.count - placed + waiting.leftOut
            let row =
                count == waiting.leftOut
                ? waiting.more ?? Self.more(count, of: .inReview, board: board.board, locale: locale)
                : Self.more(count, of: .inReview, board: board.board, locale: locale)
            let slot = Frame(x: start + placed * (paperWidth + paperGap), y: tray.y + 1, width: trayMoreWidth, height: 8)
            more = More(
                frame: slot, desk: nil, label: slot, board: board.board, list: .inReview, count: count, row: row,
                short: "\(number(count, locale)) more")
        }
        return Tray(frame: tray, label: label, title: titled ? trayTitle : nil, papers: papers, more: more)
    }

    // MARK: - What it leaves out

    /// The floor's last place, for `count` boards it has no room for.
    static func boardsLeftOut(_ count: Int, in cell: Frame, locale: Locale) -> LeftOut {
        let text = "\(number(count, locale)) more \(count == 1 ? "board" : "boards")"
        let detail = "Choose one in the sidebar to show it here first."
        return LeftOut(frame: cell, count: count, text: text, detail: detail, voiceOver: "\(text), not shown here. \(detail)")
    }

    // MARK: - The person's own office

    /// The person's own office: their desk, and a paper for each thing that waits on them, as
    /// many as it holds, its last place for the rest while there are more. A question (CC-67) is
    /// a paper of its own, with the room's words for it, and opens the session's place.
    static func own(_ screen: WorldScreen, in frame: Frame) -> Own {
        let waiting = screen.waiting
        let wall = Frame(x: frame.x, y: frame.y, width: frame.width, height: min(ownWall, frame.height))
        let floor = Frame(x: frame.x, y: wall.maxY, width: frame.width, height: frame.maxY - wall.maxY)
        let inbox = Frame(x: frame.x + 29, y: wall.maxY + 2, width: frame.width - 32, height: 10)
        let names = Dictionary(screen.boards.map { ($0.board, $0.board.repo) }, uniquingKeysWith: { first, _ in first })
        let items = waiting.requests + waiting.questions + waiting.review
        // Everything that waits, the requests and tasks the boards' views left out among them.
        let all = max(waiting.total, items.count + screen.boards.map { $0.waiting?.leftOut ?? 0 }.reduce(0, +))
        let step = inboxPaperWidth + inboxGap
        let fit = (inbox.width + inboxGap) / step
        let isShort = all > items.count || items.count > fit
        let held = isShort ? max(0, (inbox.width - inboxPaperWidth) / step) : fit
        let placed = min(items.count, held)
        let papers = items.prefix(placed).enumerated().map { index, item in
            Paper(
                item: item, frame: Frame(x: inbox.x + index * step, y: inbox.y, width: inboxPaperWidth, height: inbox.height),
                caption: names[item.board])
        }
        var leftOut: LeftOut?
        if isShort, inbox.width >= inboxPaperWidth {
            let count = all - placed
            let number = Self.number(count, screen.locale)
            leftOut = LeftOut(
                frame: Frame(x: inbox.x + placed * step, y: inbox.y, width: inboxPaperWidth, height: inbox.height), count: count,
                text: "\(number) more not listed here", detail: nil, voiceOver: "\(number) more waiting, not listed here")
        }
        return Own(
            frame: frame, wall: wall, floor: floor, heading: Frame(x: frame.x + 3, y: frame.y + 1, width: frame.width - 6, height: 6),
            title: ownTitle, count: waiting.count, parts: waiting.parts, voiceOver: "\(ownTitle), \(waiting.voiceOver)",
            figure: Frame(x: frame.x + 8, y: wall.maxY + 1, width: 12, height: 10),
            desk: Frame(x: frame.x + 3, y: wall.maxY + 10, width: 22, height: 5), inbox: inbox, papers: papers, leftOut: leftOut,
            empty: all == 0 ? waiting.voiceOver : nil)
    }
}

/// A control of the Office, as keyboard focus and SwiftUI's identity know it: by what it is and
/// the board or the item it is of, never by the place it opens, which more than one control can
/// share: a board's bubbles all open its access requests.
public enum OfficeSpot: Hashable, Sendable {
    /// A room's sign, which opens its Board page.
    case sign(BoardName)
    /// A task's desk, which opens its page.
    case desk(WorldItem.Key)
    /// The speech bubble over a task's desk, which opens its board's access requests.
    case bubble(WorldItem.Key)
    /// A paper in a room's tray: a task In Review, which opens its page.
    case paper(WorldItem.Key)
    /// The last place of a room's floor or tray: how many more of the list, the Board page.
    case more(BoardName, BoardView.GrowingList)
    /// A paper in the person's own office: a request, a question or a task In Review, which
    /// opens its place.
    case inbox(WorldItem.Key)
}
