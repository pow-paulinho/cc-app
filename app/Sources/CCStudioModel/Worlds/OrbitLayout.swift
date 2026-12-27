import CCBoardView
import Foundation

/// Places Orbit's picture (CC-56): the person, the rings, the bodies and each ring's items, for
/// any number of boards and items, inside the size the picture is drawn at. The same screen and
/// size always give the same picture. Nothing is drawn over anything else: what does not fit is
/// left out, and counted, ring by ring, in ``OrbitPicture/LeftOut`` and in a control at the
/// ring's end, which opens the list that holds it all.
///
/// The person sits at the centre, and the bodies round them on an ellipse that keeps every
/// body inside the picture: the board the person chose at the top, on the outermost ring and so
/// nearer the person than any other, its words beside its disc; then the others clockwise, in
/// the sidebar's order from it, their words under their discs. Each body has a sector of the
/// picture, the chosen board's twice another's, and its items sit on the rings inside it:
/// requests on the innermost, then tasks In Review, then tasks In Progress, each ring's in the
/// room's order, clockwise, centred on the body where they fit. The questions of the sessions the
/// person started (CC-67) sit on no ring: the person and the top bar count them with the rest.
public enum OrbitLayout {
    /// The sizes the picture is made of, which the view takes from the design system's tokens.
    public struct Metrics: Equatable, Sendable {
        /// The room kept clear along the picture's edges.
        public var margin: Double
        /// The least room between two things the picture draws.
        public var gap: Double
        /// A body's disc: its diameter.
        public var bodyDisc: Double
        /// A body's words, under its disc: its name and its state.
        public var bodyTag: OrbitSize
        /// The person's disc: its diameter.
        public var personDisc: Double
        /// The person's word, under the disc: 'You'.
        public var personTag: OrbitSize
        /// An item's chip, its id on it; what a ring leaves out takes a chip as high, as wide as
        /// its words need.
        public var item: OrbitSize
        /// A ring's title: the height of its pill.
        public var labelHeight: Double
        /// The widest a letter of a ring's title, or of a chip's words, is drawn.
        public var letter: Double
        /// The room inside a pill before and after its words.
        public var labelInset: Double

        public init(
            margin: Double, gap: Double, bodyDisc: Double, bodyTag: OrbitSize, personDisc: Double, personTag: OrbitSize,
            item: OrbitSize, labelHeight: Double, letter: Double, labelInset: Double
        ) {
            self.margin = margin
            self.gap = gap
            self.bodyDisc = bodyDisc
            self.bodyTag = bodyTag
            self.personDisc = personDisc
            self.personTag = personTag
            self.item = item
            self.labelHeight = labelHeight
            self.letter = letter
            self.labelInset = labelInset
        }
    }

    /// How much of the bodies' ellipse the outermost ring takes: the rest is the bodies'.
    static let outerShare = 0.8
    /// The farthest the board the person chose sits, as a share of the bodies' ellipse: on the
    /// outermost ring where it can, and always nearer than any other body, all of which sit on
    /// the ellipse.
    static let chosenShare = 0.9
    /// How many times another board's sector the chosen board's is.
    static let chosenWeight = 2.0
    /// How far apart along a ring, in points, the places tried for a chip are.
    static let step = 2.0

    /// The picture of `screen` at `size`.
    public static func picture(_ screen: WorldScreen, size: OrbitSize, metrics: Metrics) -> OrbitPicture {
        let field = OrbitRect(x: 0, y: 0, width: max(size.width, 0), height: max(size.height, 0))
        // Everything the picture draws lies inside its margin.
        let bounds = field.grown(by: -metrics.margin)

        // The bodies' ellipse: a body's disc sits on it, its words under the disc, each whole
        // inside the margin. Never taller than wide, so that the top of it, where the chosen
        // board sits, is as near the person as any point of it.
        let tagWidth = max(metrics.bodyDisc, metrics.bodyTag.width)
        let above = metrics.bodyDisc / 2
        let below = metrics.bodyDisc / 2 + metrics.gap / 2 + metrics.bodyTag.height
        let centre = OrbitPoint(x: field.width / 2, y: (field.height + above - below) / 2)
        let orbitX = max(0, field.width / 2 - metrics.margin - tagWidth / 2)
        let orbitY = max(0, min(centre.y - metrics.margin - above, orbitX))
        let orbit = OrbitEllipse(centre: centre, radiusX: orbitX, radiusY: orbitY)

        let person = self.person(screen.waiting, at: centre, metrics: metrics)
        let rings = self.rings(round: person, orbit: orbit, metrics: metrics)
        // The chosen board's disc, on the outermost ring at the top.
        let outermost = rings.last?.ellipse.radiusY ?? orbitY
        let chosenAt = OrbitPoint(x: centre.x, y: centre.y - min(outermost, orbitY * chosenShare))

        // The boards, the chosen first, then the others in the sidebar's order from it.
        let chosen = screen.boards.firstIndex { $0.board == screen.focus } ?? 0
        let order = Array(screen.boards[chosen...] + screen.boards[..<chosen])
        let fixed = [person.frame] + rings.map(\.label)
        var bodies: [OrbitPicture.Body] = []
        for count in stride(from: order.count, through: 1, by: -1) {
            let tried = self.bodies(Array(order.prefix(count)), on: orbit, chosenAt: chosenAt, metrics: metrics)
            if fits(tried.map(\.frame), inside: bounds, clear: fixed, gap: metrics.gap) {
                bodies = tried
                break
            }
        }

        var taken = fixed + bodies.map(\.frame)
        var items: [OrbitPicture.Item] = []
        var more: [OrbitPicture.More] = []
        var leftOut: [WorldItem.Key] = []
        for body in bodies {
            for ring in rings {
                let placed = place(ring: ring, of: body, bounds: bounds, taken: taken, metrics: metrics, locale: screen.locale)
                items += placed.items
                more += placed.more.map { [$0] } ?? []
                leftOut += placed.leftOut
                taken += placed.items.map(\.frame) + (placed.more.map { [$0.frame] } ?? [])
            }
        }
        let drawn = Set(bodies.map(\.board.board))
        let boardsLeftOut = screen.boards.filter { !drawn.contains($0.board) }
        for board in boardsLeftOut {
            leftOut += (board.waiting?.items ?? []).map(\.key) + (board.working?.items ?? []).map(\.key)
        }
        return OrbitPicture(
            size: OrbitSize(width: field.width, height: field.height), locale: screen.locale, person: person, rings: rings,
            bodies: bodies, items: items, more: more,
            leftOut: OrbitPicture.LeftOut(boards: boardsLeftOut.map(\.board), items: leftOut))
    }

    // MARK: - The person and the rings

    /// The person: the disc and its word, centred on the picture's centre.
    static func person(_ waiting: WorldWaiting, at centre: OrbitPoint, metrics: Metrics) -> OrbitPicture.Person {
        let size = OrbitSize(
            width: max(metrics.personDisc, metrics.personTag.width),
            height: metrics.personDisc + metrics.gap / 2 + metrics.personTag.height)
        let frame = OrbitRect(centre: centre, size: size)
        let disc = OrbitRect(
            x: centre.x - metrics.personDisc / 2, y: frame.minY, width: metrics.personDisc, height: metrics.personDisc)
        return OrbitPicture.Person(disc: disc, frame: frame, voiceOver: "\(OrbitPicture.you), \(waiting.voiceOver)")
    }

    /// The three rings: the innermost far enough round the person that a chip anywhere on it
    /// is a gap clear of the person, the outermost most of the way to the bodies, the middle one
    /// halfway, each at least a chip and a gap from the next. Each one's title sits at its foot.
    static func rings(round person: OrbitPicture.Person, orbit: OrbitEllipse, metrics: Metrics) -> [OrbitPicture.Ring] {
        let chip = metrics.item
        // A chip's centre clears the person outside this rectangle round the centre. An ellipse
        // as wide and as high as it is, by the square root of two, passes through its corners:
        // the rectangle lies inside the ellipse, and a chip clears the person all the way round.
        let clearX = person.frame.width / 2 + metrics.gap + chip.width / 2
        let clearY = person.frame.height / 2 + metrics.gap + chip.height / 2
        let innerX = clearX * 2.0.squareRoot()
        let innerY = clearY * 2.0.squareRoot()
        let spacing = chip.height + metrics.gap
        let outerX = max(innerX + 2 * spacing, orbit.radiusX * outerShare)
        let outerY = max(innerY + 2 * spacing, orbit.radiusY * outerShare)
        let radii = [(innerX, innerY), ((innerX + outerX) / 2, (innerY + outerY) / 2), (outerX, outerY)]
        return zip(OrbitPicture.kinds, radii).map { kind, radius in
            let ellipse = OrbitEllipse(centre: orbit.centre, radiusX: radius.0, radiusY: radius.1)
            let title = OrbitPicture.title(of: kind)
            let label = OrbitSize(width: Double(title.count) * metrics.letter + 2 * metrics.labelInset, height: metrics.labelHeight)
            return OrbitPicture.Ring(kind: kind, ellipse: ellipse, label: OrbitRect(centre: ellipse.point(at: .pi), size: label))
        }
    }

    // MARK: - The bodies

    /// `boards` round the person: the first, the chosen board, at the top, at `chosenAt`, its
    /// words beside its disc, where the rings below it stay clear; the others on `orbit`, each at
    /// the middle of its sector, its words under its disc.
    static func bodies(_ boards: [WorldBoard], on orbit: OrbitEllipse, chosenAt: OrbitPoint, metrics: Metrics)
        -> [OrbitPicture.Body]
    {
        let unit = boards.count > 1 ? 2 * Double.pi / (Double(boards.count - 1) + chosenWeight) : 2 * Double.pi
        let discSize = OrbitSize(width: metrics.bodyDisc, height: metrics.bodyDisc)
        return boards.enumerated().map { index, board in
            let sector: ClosedRange<Double>
            let disc: OrbitRect
            let tag: OrbitRect
            if index == 0 {
                let half = boards.count > 1 ? unit * chosenWeight / 2 : Double.pi
                sector = -half...half
                disc = OrbitRect(centre: chosenAt, size: discSize)
                tag = OrbitRect(
                    x: disc.maxX + metrics.gap / 2, y: chosenAt.y - metrics.bodyTag.height / 2, width: metrics.bodyTag.width,
                    height: metrics.bodyTag.height)
            } else {
                let start = unit * chosenWeight / 2 + Double(index - 1) * unit
                sector = start...(start + unit)
                let point = orbit.point(at: start + unit / 2)
                disc = OrbitRect(centre: point, size: discSize)
                tag = OrbitRect(
                    x: point.x - metrics.bodyTag.width / 2, y: disc.maxY + metrics.gap / 2, width: metrics.bodyTag.width,
                    height: metrics.bodyTag.height)
            }
            let state = status(of: board)
            return OrbitPicture.Body(
                board: board, isChosen: index == 0, disc: disc, tag: tag, angle: index == 0 ? 0 : sector.lowerBound + unit / 2,
                sector: sector, status: state.text, statusTone: state.tone, notice: state.notice, signature: signature(of: board.board))
        }
    }

    /// What a body says under its name: the sidebar's 'Not paired any more' once the board's key
    /// stopped working; its last read, in the room's tone, while its last read did not work;
    /// else 'N waiting', or its last read while nothing waits. With the room's line, which the
    /// body says when asked.
    static func status(of board: WorldBoard) -> (text: String, tone: StudioTone?, notice: String?) {
        switch board.read {
        case .notPaired(let notice):
            (board.row.notPaired ?? notice.text, notice.tone, notice.text)
        case .notice(let notice):
            (board.lastRead, notice.tone, notice.text)
        case .loading(let loading):
            (board.lastRead, nil, loading.text)
        case .current:
            (board.row.waiting ?? board.lastRead, nil, nil)
        }
    }

    /// Nine dots from the board's name, the same each time: FNV-1a of its UTF-8, never all off.
    static func signature(of board: BoardName) -> [Bool] {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in board.description.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let dots = (0..<9).map { hash >> UInt64($0) & 1 == 1 }
        return dots.contains(true) ? dots : (0..<9).map { $0 == 4 }
    }

    /// Whether every one of `frames` lies inside `bounds`, clear of `fixed` and of each other.
    static func fits(_ frames: [OrbitRect], inside bounds: OrbitRect, clear fixed: [OrbitRect], gap: Double) -> Bool {
        for (index, frame) in frames.enumerated() {
            guard frame.lies(inside: bounds), !fixed.contains(where: { $0.overlaps(frame, gap: gap) }) else { return false }
            if frames[..<index].contains(where: { $0.overlaps(frame, gap: gap) }) { return false }
        }
        return true
    }

    // MARK: - The items

    /// A board's items on a ring, what the layout leaves out of them, and the control that says
    /// so.
    struct Placed {
        var items: [OrbitPicture.Item] = []
        var more: OrbitPicture.More?
        var leftOut: [WorldItem.Key] = []
    }

    /// Places a board's items on a ring, inside its sector, clear of everything `taken`: in the
    /// room's order, clockwise, centred on the body where they fit, and from the sector's start
    /// where that fits more. What does not fit is left out and said by a control after the
    /// last, for which the last item gives way where nothing else leaves room, with what the
    /// board's view left out, counted in `locale`.
    static func place(
        ring: OrbitPicture.Ring, of body: OrbitPicture.Body, bounds: OrbitRect, taken: [OrbitRect], metrics: Metrics,
        locale: Locale
    ) -> Placed {
        let (list, view, unlisted) = items(on: ring.kind, of: body.board)
        let ellipse = ring.ellipse
        let turn = step / max(ellipse.radiusX, ellipse.radiusY, 1)
        let sector = body.sector
        let chip = metrics.item
        // Where a run of the items centred on the body starts: as far before the middle of the
        // sector as the run, packed with nothing else in its way, reaches after its start.
        let gap = metrics.gap
        let run = sweep(list.count, on: ellipse, from: sector.lowerBound, to: sector.upperBound, size: chip, turn: turn, gap: gap) {
            _ in true
        }
        let span = (run.last ?? sector.lowerBound) - (run.first ?? sector.lowerBound)
        let middle = (sector.lowerBound + sector.upperBound) / 2
        let clear: (OrbitRect) -> Bool = { frame in
            frame.lies(inside: bounds) && !taken.contains { $0.overlaps(frame, gap: gap) }
        }
        var angles = sweep(list.count, on: ellipse, from: middle - span / 2, to: sector.upperBound, size: chip, turn: turn, gap: gap, clear)
        if angles.count < list.count {
            let fromStart = sweep(
                list.count, on: ellipse, from: sector.lowerBound, to: sector.upperBound, size: chip, turn: turn, gap: gap, clear)
            if fromStart.count > angles.count { angles = fromStart }
        }
        var placed = Placed()
        placed.items = zip(list, angles).map { item, angle in
            OrbitPicture.Item(item: item, frame: OrbitRect(centre: ellipse.point(at: angle), size: chip))
        }
        // What is left out, said after the last item drawn: the last gives way while there is
        // no room for it.
        while let words = more(
            list.count - placed.items.count, of: ring.kind, on: body.board, view: view, leftOut: unlisted, locale: locale)
        {
            let size = OrbitSize(width: max(chip.width, Double(words.text.count) * metrics.letter + 2 * metrics.labelInset), height: chip.height)
            let from = placed.items.isEmpty ? sector.lowerBound : angles[placed.items.count - 1] + turn
            let others = placed.items.map(\.frame)
            let spot = sweep(1, on: ellipse, from: from, to: sector.upperBound, size: size, turn: turn, gap: gap) { frame in
                clear(frame) && !others.contains { $0.overlaps(frame, gap: gap) }
            }
            if let angle = spot.first {
                placed.more = OrbitPicture.More(
                    key: OrbitPicture.More.Key(board: body.board.board, ring: ring.kind),
                    count: list.count - placed.items.count + unlisted, text: words.text, voiceOver: words.voiceOver, place: words.place,
                    frame: OrbitRect(centre: ellipse.point(at: angle), size: size))
                break
            }
            guard !placed.items.isEmpty else { break }
            placed.items.removeLast()
        }
        placed.leftOut = list.dropFirst(placed.items.count).map(\.key)
        return placed
    }

    /// The angles, clockwise from `from` to `to`, `turn` apart, of up to `count` chips of `size`
    /// on `ellipse`: each the first after the last at which a chip is `clear`, and `gap` clear of
    /// the chips before it.
    static func sweep(
        _ count: Int, on ellipse: OrbitEllipse, from: Double, to: Double, size: OrbitSize, turn: Double, gap: Double,
        _ clear: (OrbitRect) -> Bool
    ) -> [Double] {
        var angles: [Double] = []
        var frames: [OrbitRect] = []
        var angle = from
        while angles.count < count, angle <= to {
            let frame = OrbitRect(centre: ellipse.point(at: angle), size: size)
            if clear(frame), !frames.contains(where: { $0.overlaps(frame, gap: gap) }) {
                angles.append(angle)
                frames.append(frame)
            }
            angle += turn
        }
        return angles
    }

    /// A board's items on a ring, in the room's order, the room's words for the tasks the
    /// board's view left out of them, and how many it left out (CC-55). No ring holds a question
    /// (CC-67): Orbit counts them, in its top bar and its person, and in each body's 'N waiting'.
    static func items(on ring: WorldItem.Kind, of board: WorldBoard) -> (items: [WorldItem], view: LinkRow?, leftOut: Int) {
        switch ring {
        case .request: ((board.waiting?.items ?? []).filter { $0.kind == .request }, nil, 0)
        case .review: ((board.waiting?.items ?? []).filter { $0.kind == .review }, board.waiting?.more, board.waiting?.leftOut ?? 0)
        case .working: (board.working?.items ?? [], board.working?.more, board.working?.leftOut ?? 0)
        case .question: ([], nil, 0)
        }
    }

    /// What the control at a ring's end says of what is not drawn, and the list that holds it
    /// all: `count` items the picture leaves out of those the board's view listed, and the
    /// `leftOut` tasks the view left out, counted together as the Office counts them (CC-55), in
    /// `locale`. On the chip, '37 more'. To VoiceOver, '3 more access requests on pow/cc-app,
    /// not drawn here. Access requests', or '37 more In Progress on pow/cc-app, not drawn here.
    /// Board'; and the room's own words while the board's view alone left tasks out, '34 more
    /// In Progress, not listed here. Board'. Nil while nothing is left out.
    static func more(
        _ count: Int, of ring: WorldItem.Kind, on board: WorldBoard, view: LinkRow?, leftOut: Int, locale: Locale
    ) -> (text: String, voiceOver: String, place: Place)? {
        let total = count + leftOut
        guard total > 0 else { return nil }
        let number = OrbitPicture.number(total, locale)
        switch ring {
        case .question:
            // No ring holds a question, so none leaves one out.
            return nil
        case .request:
            let what = total == 1 ? "access request" : "access requests"
            return (
                "\(number) more", "\(number) more \(what) on \(board.name), not drawn here. \(requestsTitle)",
                board.waiting?.requests?.place ?? .requests(board.board)
            )
        case .review, .working:
            if count == 0, let view {
                return ("\(number) more", view.voiceOver, view.place)
            }
            let state = ring == .review ? "In Review" : "In Progress"
            return (
                "\(number) more", "\(number) more \(state) on \(board.name), not drawn here. \(BoardPagePresenter.title)",
                view?.place ?? board.boardPage?.place ?? .board(board.board)
            )
        }
    }

    /// The title of a board's access requests, where what a ring leaves out of them opens.
    static let requestsTitle = "Access requests"
}
