import CCBoardView
import Foundation

/// Orbit (CC-56): a world that draws the person at the centre and every paired board around
/// them, the board the person chose nearest, at the top. Round the person run three rings, by
/// how soon what sits on them needs the person: pending access requests on the innermost,
/// 'Needs you now'; tasks In Review on the next, 'To review'; tasks In Progress on the
/// outermost, 'Working'. Each board's items sit on those rings in the part of the picture that
/// lies towards the board, so that what is closer to the person needs them sooner.
///
/// ``OrbitLayout`` makes the picture from a ``WorldScreen`` and the size it is drawn at, and it
/// is the same picture each time: nothing orbits, so every item can be read and pressed where
/// it is. The view draws it, every body and item a control that opens the place the world's
/// presenter gave it, with the room's VoiceOver words for the same row. What does not fit the
/// window is counted, never drawn over something else.
public struct OrbitPicture: Equatable, Sendable {
    /// One of the three rings round the person.
    public struct Ring: Equatable, Sendable, Identifiable {
        /// What sits on it: requests on the innermost, then tasks In Review, then tasks In
        /// Progress.
        public let kind: WorldItem.Kind
        public let ellipse: OrbitEllipse
        /// Where its title sits: on the ring, at its foot.
        public let label: OrbitRect

        /// 'Needs you now', 'To review' or 'Working'.
        public var title: String { OrbitPicture.title(of: kind) }
        public var id: WorldItem.Kind { kind }
    }

    /// The person, at the centre: a disc, and 'You' under it.
    public struct Person: Equatable, Sendable {
        public let disc: OrbitRect
        /// The disc and its word.
        public let frame: OrbitRect
        /// What VoiceOver reads: 'You', and what waits on the person across every board, as the
        /// world sums the boards up: 'You, 7 waiting, 2 requests, 5 in review'. It counts the
        /// questions of the sessions the person started (CC-67), which no ring draws: 'You, 9
        /// waiting, 2 requests, 5 in review, 2 questions'.
        public let voiceOver: String

        /// 'You'.
        public var title: String { OrbitPicture.you }
    }

    /// A paired board, drawn as a body round the person: a disc, and its name and its state,
    /// under the disc or, for the board the person chose, beside it. Pressed, it becomes the
    /// board the person chose, which Orbit draws nearest.
    public struct Body: Equatable, Sendable, Identifiable {
        public let board: WorldBoard
        /// Whether it is the board the person chose, nearest the person, at the top.
        public let isChosen: Bool
        public let disc: OrbitRect
        /// Where its name and its state sit: under its disc, or beside it for the chosen board.
        public let tag: OrbitRect
        /// Where it sits round the person, in radians clockwise from the top.
        public let angle: Double
        /// The part of the picture its items sit in, round the person: from its first angle to
        /// its last, clockwise from the top.
        public let sector: ClosedRange<Double>
        /// Its state, under its name: 'Not paired any more', its last read when its last read
        /// did not work, '4 waiting', or its last read while nothing waits.
        public let status: String
        /// The state's colour, while its last read did not work.
        public let statusTone: StudioTone?
        /// The room's line while its last read did not work, or while nothing has been read of
        /// it yet: what the body says when asked.
        public let notice: String?
        /// Nine dots, three by three, which tell the boards apart at a glance: the same board
        /// always has the same ones.
        public let signature: [Bool]

        /// The disc and its words.
        public var frame: OrbitRect { disc.union(tag) }
        /// `tenant/repo`.
        public var name: String { board.name }
        /// The sidebar's words for the board: '<tenant>/<repo>, N waiting, M working'.
        public var voiceOver: String { board.row.voiceOver }
        /// Its room: opened from a world, it makes the board the one the person chose.
        public var place: Place { .room(board.board) }
        public var intent: WorldIntent { .open(place) }
        public var stop: Stop { .body(board.board) }
        public var id: BoardName { board.board }
    }

    /// An item on a ring: a request, a task In Review or a task In Progress, as its id on a chip.
    public struct Item: Equatable, Sendable, Identifiable {
        public let item: WorldItem
        public let frame: OrbitRect

        /// What the chip says: the request's id, such as REQ-12, or the task's, such as CC-14.
        public var label: String { item.key.id }
        /// The ring it sits on.
        public var ring: WorldItem.Kind { item.kind }
        /// The room's words for the same row.
        public var voiceOver: String { item.voiceOver }
        /// What the chip says when asked: the task's title, or the request's id and what it asks.
        public var help: String { item.title }
        public var place: Place { item.place }
        public var intent: WorldIntent { .open(item.place) }
        public var stop: Stop { .item(item.key) }
        public var id: WorldItem.Key { item.key }
    }

    /// What the picture leaves out of a board's items on a ring, as one control at their end,
    /// which opens the list that holds them all: the board's access requests, or its Board page.
    public struct More: Equatable, Sendable, Identifiable {
        /// A board and a ring.
        public struct Key: Hashable, Sendable {
            public let board: BoardName
            public let ring: WorldItem.Kind

            public init(board: BoardName, ring: WorldItem.Kind) {
                self.board = board
                self.ring = ring
            }
        }

        public let key: Key
        /// How many of the board's items on the ring are not drawn: those the picture leaves out
        /// of the ones the board's view listed, and the tasks the view left out (CC-55), counted
        /// together.
        public let count: Int
        /// '37 more'.
        public let text: String
        /// '37 more In Review on pow/cc-app, not drawn here. Board'; or the room's words while
        /// the board's view alone left tasks out: '34 more In Review, not listed here. Board'.
        public let voiceOver: String
        public let place: Place
        public let frame: OrbitRect

        public var intent: WorldIntent { .open(place) }
        public var stop: Stop { .more(key) }
        public var id: Key { key }
    }

    /// A control of the picture, as keyboard focus names it: a body, an item, or what the
    /// picture leaves out of a ring. An item is named by its key, never by its place, which
    /// several items share.
    public enum Stop: Hashable, Sendable {
        case body(BoardName)
        case item(WorldItem.Key)
        case more(More.Key)

        /// The board it belongs to.
        public var board: BoardName {
            switch self {
            case .body(let board): board
            case .item(let key): key.board
            case .more(let key): key.board
            }
        }
    }

    /// An arrow key.
    public enum Move: Sendable {
        case up, down, left, right
    }

    /// What the picture leaves out of the screen it was made from.
    public struct LeftOut: Equatable, Sendable {
        /// The boards it has no room for, in the sidebar's order.
        public let boards: [BoardName]
        /// The items it has no room for, those of the boards it leaves out included.
        public let items: [WorldItem.Key]

        /// Whether it leaves nothing out.
        public var isEmpty: Bool { boards.isEmpty && items.isEmpty }

        /// How many of a board's items on a ring it leaves out.
        public func count(of board: BoardName, on ring: WorldItem.Kind) -> Int {
            items.filter { $0.board == board && $0.kind == ring }.count
        }
    }

    /// The size it was made for.
    public let size: OrbitSize
    /// The locale it counts in: the room's (CC-55), 1,470 in English.
    public let locale: Locale
    public let person: Person
    /// The three rings, innermost first.
    public let rings: [Ring]
    /// The boards it draws: the board the person chose first, then the others clockwise, in the
    /// sidebar's order from it.
    public let bodies: [Body]
    /// The items it draws: board by board as the bodies are, ring by ring from the innermost,
    /// each ring's in the room's order, clockwise.
    public let items: [Item]
    /// What it leaves out of each ring, where it leaves something out.
    public let more: [More]
    public let leftOut: LeftOut

    /// What the picture says of what it leaves out that nothing drawn says: the boards it has
    /// no room for, and the requests and tasks of a board drawn whose ring had no room even for
    /// the control that would count them, the tasks its view left out among them (CC-55).
    /// 'Not drawn here: 4 boards, 1 request and 6 tasks'. Nil while every board is drawn and
    /// everything left out is counted on its ring.
    public var note: String? {
        let said = Set(more.map(\.key))
        let drawn = Set(bodies.map(\.board.board))
        let unsaid = leftOut.items.filter {
            drawn.contains($0.board) && !said.contains(More.Key(board: $0.board, ring: $0.kind))
        }
        let requests = unsaid.filter { $0.kind == .request }.count
        let unlisted = bodies.map { body in
            let lists: [(WorldItem.Kind, Int)] = [(.review, body.board.waiting?.leftOut ?? 0), (.working, body.board.working?.leftOut ?? 0)]
            return lists.filter { !said.contains(More.Key(board: body.board.board, ring: $0.0)) }.map(\.1).reduce(0, +)
        }.reduce(0, +)
        let parts = [
            counted(leftOut.boards.count, "board", "boards"), counted(requests, "request", "requests"),
            counted(unsaid.count - requests + unlisted, "task", "tasks"),
        ].compactMap { $0 }
        guard let last = parts.last else { return nil }
        let list = parts.count > 1 ? "\(parts.dropLast().joined(separator: ", ")) and \(last)" : last
        return "Not drawn here: \(list)"
    }

    /// '1 board', '1,470 tasks', or nil for none.
    func counted(_ count: Int, _ one: String, _ many: String) -> String? {
        count > 0 ? "\(Self.number(count, locale)) \(count == 1 ? one : many)" : nil
    }

    /// A count in `locale`, as the room writes it: 1,470 in English.
    static func number(_ value: Int, _ locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    // MARK: - Words

    /// What VoiceOver calls the picture.
    public static let title = "Boards by how soon they need you"
    /// The legend: what the rings mean.
    public static let legend = "Closer to you means it needs you sooner"
    /// The person at the centre.
    public static let you = "You"
    /// The rings, innermost first: what sits on each.
    public static let kinds: [WorldItem.Kind] = [.request, .review, .working]

    /// A ring's title. A question (CC-67) sits on no ring, and would need the person now.
    public static func title(of ring: WorldItem.Kind) -> String {
        switch ring {
        case .request, .question: "Needs you now"
        case .review: "To review"
        case .working: "Working"
        }
    }

    // MARK: - The keyboard's order

    /// Every control, in the order VoiceOver reads them and the arrow keys take them: board by
    /// board as the bodies are drawn, and on each board its body, then ring by ring from the
    /// innermost, each ring's items in the room's order, then what the picture leaves out of it.
    public var stops: [Stop] {
        bodies.flatMap { stops(of: $0.board.board) }
    }

    /// One board's controls, in the order of ``stops``.
    public func stops(of board: BoardName) -> [Stop] {
        var stops: [Stop] = [.body(board)]
        for ring in Self.kinds {
            stops += items.filter { $0.item.board == board && $0.ring == ring }.map(\.stop)
            stops += more.filter { $0.key.board == board && $0.key.ring == ring }.map(\.stop)
        }
        return stops
    }

    /// Where an arrow key takes focus from a control: left and right to the body of the board
    /// before or after its board, round the picture; down and up to the next or the last control
    /// of its board, from its body ring by ring. Nil where there is none.
    public func stop(from stop: Stop, moving move: Move) -> Stop? {
        let boards = bodies.map(\.board.board)
        guard let at = boards.firstIndex(of: stop.board) else { return nil }
        switch move {
        case .left, .right:
            guard boards.count > 1 else { return nil }
            let next = move == .right ? (at + 1) % boards.count : (at + boards.count - 1) % boards.count
            return .body(boards[next])
        case .up, .down:
            let stops = stops(of: stop.board)
            guard let index = stops.firstIndex(of: stop) else { return nil }
            let next = move == .down ? index + 1 : index - 1
            return stops.indices.contains(next) ? stops[next] : nil
        }
    }

    /// Where a control is in ``stops``: VoiceOver reads the picture in that order.
    public func index(of stop: Stop) -> Int? {
        stops.firstIndex(of: stop)
    }

    /// What a control opens.
    public func place(of stop: Stop) -> Place? {
        switch stop {
        case .body(let board): bodies.first { $0.board.board == board }?.place
        case .item(let key): items.first { $0.item.key == key }?.place
        case .more(let key): more.first { $0.key == key }?.place
        }
    }

    /// The first control that opens `place`, in the order of ``stops``: the one that takes focus
    /// again when Back closes the page it opened.
    public func stop(opening place: Place) -> Stop? {
        stops.first { self.place(of: $0) == place }
    }
}
