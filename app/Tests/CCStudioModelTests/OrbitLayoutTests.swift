import CCBoardView
import CCFixtures
import Foundation
import Testing
@testable import CCStudioModel

/// Orbit (CC-56): the world it adds, and the picture ``OrbitLayout`` places for no board, one,
/// three and many, for empty rings and crowded ones, and for a board whose read failed: inside
/// the window's size, nothing over anything else, the chosen board nearest, the same picture
/// each time, and what it leaves out counted. The states are OrbitFixtures', at the catalog's
/// pinned clock, locale and time zone.
@Suite struct OrbitLayoutTests {
    let context = StudioContext(
        now: StudioFixtures.now, locale: StudioFixtures.locale, timeZone: StudioFixtures.timeZone,
        links: StudioLinks(base: StudioFixtures.base)!)
    let commitcycle = StudioFixtures.commitcycle
    let ccApp = StudioFixtures.ccApp
    let long = StudioFixtures.long

    /// Where the Studio draws Orbit: its panel, under the world's top bar and its rule, in a
    /// window at its smallest, 960 by 640, and at the catalog's wide size, 1440 by 960. The
    /// sidebar takes 250 points and the panel's inset 12 on each side it has one. The catalog's
    /// tests check the same sizes on the Mac (CCStudioOrbit.field).
    static let sizes = [OrbitSize(width: 698, height: 559), OrbitSize(width: 1178, height: 879)]

    /// The view's sizes, as it takes them from the design system's tokens (OrbitWorld), which
    /// the catalog's tests check on the Mac (CCStudioOrbit.metrics).
    static let metrics = OrbitLayout.Metrics(
        margin: 16, gap: 8, bodyDisc: 40, bodyTag: OrbitSize(width: 128, height: 44), personDisc: 48,
        personTag: OrbitSize(width: 48, height: 24), item: OrbitSize(width: 80, height: 24), labelHeight: 20, letter: 8,
        labelInset: 8)

    func state(_ name: String) throws -> StudioState {
        try #require(OrbitFixtures.state(named: name))
    }

    func screen(_ state: StudioState) -> WorldScreen {
        WorldPresenter.screen(state, context: context)
    }

    func picture(_ screen: WorldScreen, at size: OrbitSize) -> OrbitPicture {
        OrbitLayout.picture(screen, size: size, metrics: Self.metrics)
    }

    /// Every item a screen holds, board by board.
    func everyItem(of screen: WorldScreen) -> [WorldItem] {
        screen.boards.flatMap { ($0.waiting?.items ?? []) + ($0.working?.items ?? []) }
    }

    /// Where a point lies round the picture's centre, as an angle of `ellipse`, clockwise from
    /// the top, from -π to π.
    func angle(of point: OrbitPoint, on ellipse: OrbitEllipse) -> Double {
        atan2((point.x - ellipse.centre.x) / ellipse.radiusX, -(point.y - ellipse.centre.y) / ellipse.radiusY)
    }

    /// Whether an angle lies in a sector, the angle taken whole turns round where it must.
    func lies(_ angle: Double, in sector: ClosedRange<Double>) -> Bool {
        let near = (sector.lowerBound - 1e-9)...(sector.upperBound + 1e-9)
        return [angle - 2 * .pi, angle, angle + 2 * .pi].contains { near.contains($0) }
    }

    /// What holds of every picture: what it draws lies inside its margin and clear of
    /// everything else; the chosen board is drawn first, at the top, nearer the person than any
    /// other; the boards follow the sidebar's order from it; each item sits on its ring, inside
    /// its board's sector; each item is drawn or left out, once; and what a ring leaves out is
    /// counted on the control at its end, unless it leaves out every item of the ring.
    func checkWhole(_ picture: OrbitPicture, of screen: WorldScreen, _ name: String) {
        let metrics = Self.metrics
        let field = OrbitRect(x: 0, y: 0, width: picture.size.width, height: picture.size.height)
        let bounds = field.grown(by: -metrics.margin)
        let placed = picture.bodies.map(\.frame) + picture.items.map(\.frame) + picture.more.map(\.frame)
        for frame in placed {
            #expect(frame.lies(inside: bounds), "\(name): \(frame) lies outside \(bounds)")
        }
        let fixed = [picture.person.frame] + picture.rings.map(\.label)
        for (index, frame) in placed.enumerated() {
            for other in fixed + placed[..<index] {
                #expect(!frame.overlaps(other, gap: metrics.gap - 1e-9), "\(name): \(frame) comes within a gap of \(other)")
            }
        }
        for (index, label) in fixed.enumerated() {
            for other in fixed[..<index] {
                #expect(!label.overlaps(other), "\(name): \(label) lies over \(other)")
            }
        }
        // The chosen board first, at the top, nearest; then the sidebar's order from it.
        if let first = picture.bodies.first {
            #expect(first.isChosen && first.board.board == screen.focus && first.angle == 0, "\(name)")
            let centre = picture.person.frame.centre
            for body in picture.bodies.dropFirst() {
                #expect(!body.isChosen, "\(name)")
                #expect(
                    first.disc.centre.distance(to: centre) < body.disc.centre.distance(to: centre),
                    "\(name): \(body.name) lies as near the person as the chosen board")
            }
            let chosen = screen.boards.firstIndex { $0.board == screen.focus } ?? 0
            let order = Array(screen.boards[chosen...] + screen.boards[..<chosen]).map(\.board)
            #expect(picture.bodies.map(\.board.board) == Array(order.prefix(picture.bodies.count)), "\(name)")
            #expect(picture.leftOut.boards == screen.boards.map(\.board).filter { !picture.bodies.map(\.board.board).contains($0) })
        } else {
            #expect(picture.leftOut.boards == screen.boards.map(\.board), "\(name)")
        }
        // Each item on its ring, in its board's sector; the rings innermost first.
        #expect(picture.rings.map(\.kind) == [.request, .review, .working], "\(name)")
        for item in picture.items {
            let ring = picture.rings.first { $0.kind == item.ring }!
            let body = picture.bodies.first { $0.board.board == item.item.board }!
            let angle = angle(of: item.frame.centre, on: ring.ellipse)
            let back = ring.ellipse.point(at: angle)
            #expect(back.distance(to: item.frame.centre) < 1e-6, "\(name): \(item.label) is not on its ring")
            #expect(lies(angle, in: body.sector), "\(name): \(item.label) at \(angle) lies outside \(body.sector)")
        }
        for more in picture.more {
            let ring = picture.rings.first { $0.kind == more.key.ring }!
            let body = picture.bodies.first { $0.board.board == more.key.board }!
            let angle = angle(of: more.frame.centre, on: ring.ellipse)
            #expect(ring.ellipse.point(at: angle).distance(to: more.frame.centre) < 1e-6, "\(name): \(more.text) is not on its ring")
            #expect(lies(angle, in: body.sector), "\(name): \(more.text) at \(angle) lies outside \(body.sector)")
        }
        // Every item drawn or left out, once.
        let drawn = picture.items.map(\.item.key)
        let all = everyItem(of: screen).map(\.key)
        #expect(Set(drawn).isDisjoint(with: picture.leftOut.items), "\(name)")
        #expect(drawn.count + picture.leftOut.items.count == all.count, "\(name)")
        #expect(Set(drawn + picture.leftOut.items) == Set(all), "\(name)")
        // A ring's items are the room's, in its order, the first of them: what is left out is
        // its last, and counted where the control at the ring's end is drawn, with the tasks the
        // board's view left out (CC-55).
        var unlisted = 0
        for body in picture.bodies {
            for kind in OrbitPicture.kinds {
                let (list, _, viewLeftOut) = OrbitLayout.items(on: kind, of: body.board)
                let given = list.map(\.key)
                let shown = picture.items.filter { $0.item.board == body.board.board && $0.ring == kind }.map(\.item.key)
                #expect(shown == Array(given.prefix(shown.count)), "\(name): \(body.name)'s \(kind) ring")
                let count = picture.leftOut.count(of: body.board.board, on: kind)
                #expect(count == given.count - shown.count, "\(name)")
                let more = picture.more.first { $0.key == OrbitPicture.More.Key(board: body.board.board, ring: kind) }
                if count + viewLeftOut > 0 {
                    #expect(more != nil || shown.isEmpty, "\(name): \(body.name)'s \(kind) ring leaves \(count) out unsaid")
                }
                if let more {
                    #expect(more.count == count + viewLeftOut, "\(name)")
                    #expect(more.text == "\(OrbitPicture.number(more.count, StudioFixtures.locale)) more", "\(name)")
                } else {
                    unlisted += viewLeftOut
                }
            }
        }
        // What no control says, the note says: the boards left out, and the requests and tasks
        // of a board drawn whose ring has no control, the tasks its view left out among them.
        let said = Set(picture.more.map(\.key))
        let unsaid = picture.leftOut.items.filter { key in
            picture.bodies.contains { $0.board.board == key.board } && !said.contains(.init(board: key.board, ring: key.kind))
        }
        let words = [
            (picture.leftOut.boards.count, "board"), (unsaid.filter { $0.kind == .request }.count, "request"),
            (unsaid.filter { $0.kind != .request }.count + unlisted, "task"),
        ].filter { $0.0 > 0 }.map { "\(OrbitPicture.number($0.0, StudioFixtures.locale)) \($0.1)\($0.0 == 1 ? "" : "s")" }
        switch words.count {
        case 0: #expect(picture.note == nil, "\(name)")
        case 1: #expect(picture.note == "Not drawn here: \(words[0])", "\(name)")
        case 2: #expect(picture.note == "Not drawn here: \(words[0]) and \(words[1])", "\(name)")
        default: #expect(picture.note == "Not drawn here: \(words[0]), \(words[1]) and \(words[2])", "\(name)")
        }
        // The same screen and size give the same picture.
        #expect(OrbitLayout.picture(screen, size: picture.size, metrics: metrics) == picture, "\(name)")
    }

    // MARK: - The world

    @Test func orbitIsAWorldOfItsOwnAfterRoomsAndTheSwitcherListsIt() throws {
        #expect(World.orbit.rawValue == "orbit")
        #expect(World.orbit.name == "Orbit")
        #expect(World.orbit.voiceOver == "Orbit, every board around you")
        let rooms = try #require(World.allCases.firstIndex(of: .rooms))
        let orbit = try #require(World.allCases.firstIndex(of: .orbit))
        #expect(rooms < orbit)
        // The app's window lists it in the switcher, after Rooms, Rooms chosen.
        let counts = try #require(StudioFixtures.state(named: "counts"))
        let window = StudioPresenter.screen(counts, appearance: .system, context: context)
        let switcher = try #require(window.worlds)
        #expect(switcher.options.map(\.world) == World.allCases)
        let option = try #require(switcher.options.first { $0.world == .orbit })
        #expect(option.name == "Orbit" && option.voiceOver == "Orbit, every board around you" && !option.isSelected)
        #expect(option.intent == .show(.orbit))
        #expect(window.room != nil && window.world == nil)
        // Shown, it takes the room's place, from the world's screen.
        let shown = StudioPresenter.screen(try state("three-boards"), appearance: .system, context: context)
        #expect(shown.world == screen(try state("three-boards")) && shown.world?.world == .orbit)
        #expect(shown.room == nil && shown.worlds?.options.first { $0.isSelected }?.world == .orbit)
    }

    @Test @MainActor func theWorldStoreKeepsOrbit() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorldStore(defaults: defaults)
        store.world = .orbit
        #expect(defaults.string(forKey: AppDefaults.world) == "orbit")
        #expect(WorldStore(defaults: defaults).world == .orbit)
    }

    // MARK: - The picture

    @Test func withNoBoardThePictureHoldsThePersonAndTheRings() throws {
        var state = try #require(StudioFixtures.state(named: "no-board-paired"))
        state.show(.orbit)
        let screen = screen(state)
        for size in Self.sizes {
            let picture = picture(screen, at: size)
            checkWhole(picture, of: screen, "no board at \(size)")
            #expect(picture.bodies.isEmpty && picture.items.isEmpty && picture.more.isEmpty && picture.leftOut.isEmpty)
            #expect(picture.rings.count == 3)
            #expect(picture.person.title == "You")
            #expect(picture.person.voiceOver == "You, No board is paired with this Mac")
            // The person at the centre, inside the picture, and each ring round them.
            #expect(abs(picture.person.frame.centre.x - size.width / 2) < 1e-9)
            for ring in picture.rings {
                #expect(ring.ellipse.centre == picture.person.frame.centre)
                #expect(ring.ellipse.frame.lies(inside: OrbitRect(x: 0, y: 0, width: size.width, height: size.height)))
                #expect(ring.ellipse.radiusX > picture.person.frame.width / 2 && ring.ellipse.radiusY > picture.person.frame.height / 2)
            }
            let pairs = zip(picture.rings, picture.rings.dropFirst())
            #expect(pairs.allSatisfy { $0.ellipse.radiusX < $1.ellipse.radiusX && $0.ellipse.radiusY < $1.ellipse.radiusY })
        }
    }

    @Test func oneBoardIsChosenAtTheTopWithEveryItemOnItsRing() throws {
        let screen = screen(try state("one-board"))
        let board = try #require(screen.boards.first)
        for size in Self.sizes {
            let picture = picture(screen, at: size)
            checkWhole(picture, of: screen, "one board at \(size)")
            #expect(picture.leftOut.isEmpty && picture.more.isEmpty)
            let body = try #require(picture.bodies.first)
            #expect(picture.bodies.count == 1)
            #expect(body.isChosen && body.sector == -Double.pi...Double.pi)
            #expect(abs(body.disc.centre.x - size.width / 2) < 1e-9 && body.disc.centre.y < picture.person.frame.minY)
            // Requests on the innermost ring, tasks In Review on the next, tasks In Progress on the outermost.
            #expect(picture.items.filter { $0.ring == .request }.map(\.label) == ["REQ-88", "REQ-91"])
            #expect(picture.items.filter { $0.ring == .review }.map(\.label) == ["CC-1419", "CC-1425"])
            #expect(picture.items.filter { $0.ring == .working }.map(\.label) == ["CC-1431", "CC-1428", "CC-1440"])
            // Each item's words, place and press are its row's in the room, as the world gave them.
            let given = (board.waiting?.items ?? []) + (board.working?.items ?? [])
            #expect(picture.items.map(\.item) == given)
            for item in picture.items {
                #expect(item.voiceOver == item.item.voiceOver && item.place == item.item.place && item.intent == .open(item.item.place))
                #expect(item.help == item.item.title)
            }
            // The board: the sidebar's words, its room, and what waits on it.
            #expect(body.voiceOver == board.row.voiceOver)
            #expect(body.voiceOver == "pow/commitcycle, 4 waiting, 3 working")
            #expect(body.intent == .open(.room(commitcycle)))
            #expect(body.status == "4 waiting" && body.statusTone == nil && body.notice == nil)
            #expect(picture.person.voiceOver == "You, 4 waiting, 2 requests, 2 in review")
            // Closer to the person, sooner: the requests nearest, the tasks In Progress farthest.
            let centre = picture.person.frame.centre
            let nearest = { (kind: WorldItem.Kind) in
                picture.items.filter { $0.ring == kind }.map { $0.frame.centre.distance(to: centre) }.min() ?? 0
            }
            #expect(nearest(.request) < nearest(.review) && nearest(.review) < nearest(.working))
        }
    }

    /// CC-67: Orbit counts the questions of the sessions the person started as the Island does,
    /// in its top bar and its person, and in each body's 'N waiting'; no ring draws one, and none
    /// is said to be left out.
    @Test func orbitCountsTheQuestionsInItsPersonAndOnItsBodiesAndDrawsNoneOnARing() throws {
        let state = try state("questions")
        let screen = screen(state)
        #expect(screen.waiting.count == "8 waiting")
        #expect(screen.waiting.count == IslandPresenter.screen(state, context: context).collapsed.count)
        #expect(screen.waiting.parts == "3 requests · 3 in review · 2 questions")
        #expect(screen.waiting.questions.count == 2)
        for size in Self.sizes {
            let picture = picture(screen, at: size)
            checkWhole(picture, of: screen, "questions at \(size)")
            #expect(picture.person.voiceOver == "You, 8 waiting, 3 requests, 3 in review, 2 questions")
            // pow/cc-app's body counts its two questions with its request and its task In Review.
            let body = try #require(picture.bodies.first { $0.board.board == ccApp })
            #expect(body.isChosen && body.status == "4 waiting" && body.voiceOver == "pow/cc-app, 4 waiting, 2 working")
            // The rings hold what they always held: a question is on none, and none is left out.
            #expect(picture.rings.map(\.kind) == [.request, .review, .working])
            #expect(picture.items.allSatisfy { $0.item.kind != .question })
            #expect(picture.leftOut.items.allSatisfy { $0.kind != .question })
            #expect(picture.more.allSatisfy { $0.key.ring != .question })
            #expect(Set(picture.items.map(\.item.key) + picture.leftOut.items) == Set(everyItem(of: screen).map(\.key)))
        }
    }

    @Test func threeBoardsEachSitInTheirOwnSectorTheChosenNearest() throws {
        let screen = screen(try state("three-boards"))
        for size in Self.sizes {
            let picture = picture(screen, at: size)
            checkWhole(picture, of: screen, "three boards at \(size)")
            // The sidebar lists the boards by name: after the chosen board, the long name, then
            // pow/cc-app, round to it.
            #expect(picture.bodies.map(\.board.board) == [commitcycle, long, ccApp])
            #expect(picture.leftOut.isEmpty, "\(picture.leftOut)")
            // The chosen board's sector is twice another's; together they go once round.
            let sectors = picture.bodies.map { $0.sector.upperBound - $0.sector.lowerBound }
            #expect(abs(sectors[0] - 2 * sectors[1]) < 1e-9 && abs(sectors[1] - sectors[2]) < 1e-9)
            #expect(abs(sectors.reduce(0, +) - 2 * .pi) < 1e-9)
            #expect(picture.bodies.allSatisfy { $0.sector.contains($0.angle) })
        }
        // Whichever board the person chooses sits at the top, nearest: the others follow it.
        for board in [ccApp, long] {
            var state = try state("three-boards")
            state.select(board)
            let chosen = self.screen(state)
            for size in Self.sizes {
                let picture = picture(chosen, at: size)
                checkWhole(picture, of: chosen, "three boards, \(board) chosen, at \(size)")
                #expect(picture.bodies.first?.board.board == board)
            }
        }
    }

    @Test func aBoardWhoseReadFailedSaysSoInTheRoomsToneAndWords() throws {
        let screen = screen(try state("read-failed"))
        let unreachable = try #require(screen.boards.first { $0.board == commitcycle })
        let notPaired = try #require(screen.boards.first { $0.board == long })
        guard case .notice(let notice) = unreachable.read, case .notPaired(let stopped) = notPaired.read else {
            Issue.record("the fixture's boards read as \(unreachable.read) and \(notPaired.read)")
            return
        }
        for size in Self.sizes {
            let picture = picture(screen, at: size)
            checkWhole(picture, of: screen, "a failed read at \(size)")
            #expect(picture.bodies.count == 3 && picture.leftOut.isEmpty)
            // The board that cannot be reached: its last read, in the room's tone, the room's
            // line when asked, and what it read last on its rings.
            let first = try #require(picture.bodies.first)
            #expect(first.board.board == commitcycle && first.isChosen)
            #expect(first.status == unreachable.lastRead && first.status == "Updated 4\(nb)min ago")
            #expect(first.statusTone == notice.tone && first.notice == notice.text)
            #expect(picture.items.filter { $0.item.board == commitcycle }.count == 7)
            // The board whose key stopped working: the sidebar's words, the room's line, no item.
            let stoppedBody = try #require(picture.bodies.first { $0.board.board == long })
            #expect(stoppedBody.status == "Not paired any more" && stoppedBody.statusTone == stopped.tone)
            #expect(stoppedBody.notice == stopped.text)
            #expect(stoppedBody.voiceOver == "\(long), not paired any more")
            #expect(!picture.items.contains { $0.item.board == long } && picture.more.allSatisfy { $0.key.board != long })
            // The board read as it should be says what waits.
            let fine = try #require(picture.bodies.first { $0.board.board == ccApp })
            #expect(fine.status == "1 waiting" && fine.statusTone == nil && fine.notice == nil)
        }
    }

    @Test func emptyRingsDrawTheBoardsAndNoItem() throws {
        let screen = screen(try state("empty-rings"))
        for size in Self.sizes {
            let picture = picture(screen, at: size)
            checkWhole(picture, of: screen, "empty rings at \(size)")
            #expect(picture.bodies.count == 2)
            #expect(picture.items.isEmpty && picture.more.isEmpty && picture.leftOut.isEmpty)
            // Nothing waits: each body says when it was read, and the person hears that nothing waits.
            #expect(picture.bodies.map(\.status) == screen.boards.map(\.lastRead))
            #expect(picture.person.voiceOver == "You, Nothing waiting")
            #expect(picture.stops == [.body(commitcycle), .body(ccApp)])
        }
    }

    @Test func crowdedRingsSayWhatTheyLeaveOutAndOpenWhereItIsListed() throws {
        let screen = screen(try state("crowded-rings"))
        for size in Self.sizes {
            let picture = picture(screen, at: size)
            checkWhole(picture, of: screen, "crowded rings at \(size)")
            #expect(picture.bodies.count == 3)
            #expect(!picture.leftOut.items.isEmpty)
            // Each of the chosen board's rings holds more than it has room for: the requests,
            // and the tasks with those the board's view left out, 34 In Review and 98 In
            // Progress, counted together (CC-55).
            let unlisted: [WorldItem.Kind: Int] = [.request: 0, .review: 34, .working: 98]
            for kind in OrbitPicture.kinds {
                let count = picture.leftOut.count(of: commitcycle, on: kind)
                let more = try #require(picture.more.first { $0.key == OrbitPicture.More.Key(board: commitcycle, ring: kind) })
                #expect(count > 0 && more.count == count + (unlisted[kind] ?? 0), "\(kind) at \(size)")
                #expect(!picture.items.filter { $0.item.board == commitcycle && $0.ring == kind }.isEmpty)
            }
            let key = { (kind: WorldItem.Kind) in OrbitPicture.More.Key(board: commitcycle, ring: kind) }
            let requests = try #require(picture.more.first { $0.key == key(.request) })
            let review = try #require(picture.more.first { $0.key == key(.review) })
            let working = try #require(picture.more.first { $0.key == key(.working) })
            // The requests open the board's access requests; the tasks its Board page, which
            // lists them all.
            #expect(requests.text == "\(requests.count) more" && review.text == "\(review.count) more")
            #expect(working.text == "\(working.count) more")
            #expect(requests.place == .requests(commitcycle) && requests.intent == .open(.requests(commitcycle)))
            #expect(
                requests.voiceOver
                    == "\(requests.count) more access requests on pow/commitcycle, not drawn here. Access requests")
            #expect(review.place == .board(commitcycle) && working.place == .board(commitcycle))
            #expect(review.voiceOver == "\(review.count) more In Review on pow/commitcycle, not drawn here. Board")
            #expect(working.voiceOver == "\(working.count) more In Progress on pow/commitcycle, not drawn here. Board")
        }
    }

    @Test func whatTheBoardsViewLeftOutIsCountedWithWhatThePictureLeavesOutInTheRoomsLocale() throws {
        let locale = StudioFixtures.locale
        let board = try #require(screen(try state("crowded-rings")).boards.first { $0.board == commitcycle })
        let view = try #require(board.working?.more)
        #expect(board.working?.leftOut == 98 && board.waiting?.leftOut == 34)
        // The board's view alone left tasks out: the room's words for them.
        let words = try #require(OrbitLayout.more(0, of: .working, on: board, view: view, leftOut: 98, locale: locale))
        #expect(words.text == "98 more" && words.voiceOver == view.voiceOver && words.place == view.place)
        #expect(view.voiceOver == "98 more In Progress, not listed here. Board")
        // Both leave tasks out: counted together, as the Office counts them.
        let both = try #require(OrbitLayout.more(3, of: .working, on: board, view: view, leftOut: 98, locale: locale))
        #expect(both.text == "101 more" && both.place == view.place)
        #expect(both.voiceOver == "101 more In Progress on pow/commitcycle, not drawn here. Board")
        // In the room's locale: 1,470 in English.
        let many = try #require(OrbitLayout.more(1_467, of: .review, on: board, view: board.waiting?.more, leftOut: 3, locale: locale))
        #expect(many.text == "1,470 more" && many.voiceOver == "1,470 more In Review on pow/commitcycle, not drawn here. Board")
        #expect(OrbitLayout.more(0, of: .request, on: board, view: nil, leftOut: 0, locale: locale) == nil)
        let one = try #require(OrbitLayout.more(1, of: .request, on: board, view: nil, leftOut: 0, locale: locale))
        #expect(one.text == "1 more" && one.voiceOver == "1 more access request on pow/commitcycle, not drawn here. Access requests")
        let quiet = try #require(screen(try state("one-board")).boards.first { $0.board == commitcycle })
        #expect(OrbitLayout.more(0, of: .review, on: quiet, view: nil, leftOut: 0, locale: locale) == nil)
        let review = try #require(OrbitLayout.more(2, of: .review, on: quiet, view: nil, leftOut: 0, locale: locale))
        #expect(review.voiceOver == "2 more In Review on pow/commitcycle, not drawn here. Board" && review.place == .board(commitcycle))
        // The screen counts in the room's locale, which the picture keeps.
        let crowded = screen(try state("crowded-rings"))
        #expect(crowded.locale == locale && picture(crowded, at: Self.sizes[0]).locale == locale)
    }

    @Test func manyBoardsDrawAsManyAsFitTheChosenFirstAndCountTheRest() throws {
        for count in [6, 12, 40] {
            let screen = screen(OrbitFixtures.boards(count))
            #expect(screen.boards.count == count)
            for size in Self.sizes {
                let picture = picture(screen, at: size)
                checkWhole(picture, of: screen, "\(count) boards at \(size)")
                #expect(!picture.bodies.isEmpty && picture.bodies.count + picture.leftOut.boards.count == count)
                #expect(picture.bodies.first?.board.board == BoardName(tenant: "pow", repo: "board-01"))
                // The note says how many boards it leaves out, while it leaves any out.
                let left = picture.leftOut.boards.count
                #expect(left == 0 || picture.note?.hasPrefix("Not drawn here: \(left) board") == true)
            }
        }
        // Forty boards do not fit the smallest window; six do.
        #expect(!picture(screen(OrbitFixtures.boards(40)), at: Self.sizes[0]).leftOut.boards.isEmpty)
        #expect(picture(screen(OrbitFixtures.boards(6)), at: Self.sizes[0]).leftOut.boards.isEmpty)
    }

    @Test func everySizeKeepsThePictureWhole() throws {
        let screens = try OrbitFixtures.all.map { try screen(state($0.name)) }
        let sizes = [
            OrbitSize(width: 120, height: 90), OrbitSize(width: 420, height: 300), OrbitSize(width: 698, height: 1400),
            OrbitSize(width: 2400, height: 559), OrbitSize(width: 1600, height: 1200), OrbitSize(width: 0, height: 0),
        ]
        for (index, screen) in screens.enumerated() {
            for size in sizes {
                checkWhole(picture(screen, at: size), of: screen, "\(OrbitFixtures.all[index].name) at \(size)")
            }
        }
        // A window taller than wide puts the boards on a circle, so that the top stays nearest.
        let tall = picture(try screen(state("three-boards")), at: OrbitSize(width: 698, height: 1400))
        let centre = tall.person.frame.centre
        let distances = tall.bodies.dropFirst().map { $0.disc.centre.distance(to: centre) }
        #expect(tall.bodies.count == 3 && distances.allSatisfy { abs($0 - distances[0]) < 1e-6 })
    }

    @Test func theFixturesAtTheCatalogsSizesAreWhole() throws {
        for (name, state) in OrbitFixtures.all {
            let screen = screen(state)
            #expect(screen.world == .orbit, "\(name)")
            for size in Self.sizes {
                checkWhole(picture(screen, at: size), of: screen, "\(name) at \(size)")
            }
        }
    }

    // MARK: - The keyboard

    @Test func theKeysGoBoardByBoardAndRingByRing() throws {
        let screen = screen(try state("three-boards"))
        let picture = picture(screen, at: Self.sizes[0])
        let task = { (board: BoardName, kind: WorldItem.Kind, id: String) in
            OrbitPicture.Stop.item(WorldItem.Key(board: board, kind: kind, id: id))
        }
        #expect(
            picture.stops(of: commitcycle) == [
                .body(commitcycle), task(commitcycle, .request, "REQ-88"), task(commitcycle, .request, "REQ-91"),
                task(commitcycle, .review, "CC-1419"), task(commitcycle, .review, "CC-1425"), task(commitcycle, .working, "CC-1431"),
                task(commitcycle, .working, "CC-1428"), task(commitcycle, .working, "CC-1440"),
            ])
        #expect(picture.stops(of: ccApp) == [.body(ccApp), task(ccApp, .review, "CC-5"), task(ccApp, .working, "CC-14"), task(ccApp, .working, "CC-15")])
        #expect(picture.stops == picture.stops(of: commitcycle) + picture.stops(of: long) + picture.stops(of: ccApp))
        #expect(picture.stops.count == picture.bodies.count + picture.items.count + picture.more.count)
        // Left and right: board by board, round the picture.
        #expect(picture.stop(from: .body(commitcycle), moving: .right) == .body(long))
        #expect(picture.stop(from: .body(long), moving: .right) == .body(ccApp))
        #expect(picture.stop(from: .body(ccApp), moving: .right) == .body(commitcycle))
        #expect(picture.stop(from: .body(commitcycle), moving: .left) == .body(ccApp))
        #expect(picture.stop(from: task(ccApp, .working, "CC-15"), moving: .left) == .body(long))
        // Down and up: a board's controls, from its body ring by ring, innermost first.
        #expect(picture.stop(from: .body(commitcycle), moving: .down) == task(commitcycle, .request, "REQ-88"))
        #expect(picture.stop(from: task(commitcycle, .request, "REQ-91"), moving: .down) == task(commitcycle, .review, "CC-1419"))
        #expect(picture.stop(from: task(commitcycle, .request, "REQ-88"), moving: .up) == .body(commitcycle))
        #expect(picture.stop(from: .body(commitcycle), moving: .up) == nil)
        #expect(picture.stop(from: task(commitcycle, .working, "CC-1440"), moving: .down) == nil)
        // Walking down every board reaches every control once.
        var reached: [OrbitPicture.Stop] = []
        var board: OrbitPicture.Stop? = .body(commitcycle)
        repeat {
            var stop = board
            while let at = stop {
                reached.append(at)
                stop = picture.stop(from: at, moving: .down)
            }
            board = picture.stop(from: board!, moving: .right)
        } while board != .body(commitcycle)
        #expect(reached == picture.stops)
        // With one board, left and right go nowhere.
        let one = self.picture(self.screen(try state("one-board")), at: Self.sizes[0])
        #expect(one.stop(from: .body(commitcycle), moving: .left) == nil && one.stop(from: .body(commitcycle), moving: .right) == nil)
        // A control that is not in the picture goes nowhere.
        #expect(picture.stop(from: .body(BoardName(tenant: "pow", repo: "elsewhere")!), moving: .down) == nil)
    }

    @Test func backGivesFocusToTheFirstControlThatOpensThePlace() throws {
        let screen = screen(try state("three-boards"))
        let picture = picture(screen, at: Self.sizes[0])
        // Both requests open the board's access requests: the first takes focus.
        #expect(picture.stop(opening: .requests(commitcycle)) == .item(WorldItem.Key(board: commitcycle, kind: .request, id: "REQ-88")))
        #expect(picture.stop(opening: .task(ccApp, "CC-14")) == .item(WorldItem.Key(board: ccApp, kind: .working, id: "CC-14")))
        #expect(picture.stop(opening: .room(long)) == .body(long))
        #expect(picture.stop(opening: .zones(commitcycle)) == nil)
        for stop in picture.stops {
            let place = try #require(picture.place(of: stop))
            #expect(picture.index(of: picture.stop(opening: place)!)! <= picture.index(of: stop)!)
        }
        // The crowded rings' controls open where what they leave out is listed.
        let crowded = self.picture(self.screen(try state("crowded-rings")), at: Self.sizes[0])
        let more = try #require(crowded.more.first { $0.key.ring == .working })
        #expect(crowded.place(of: more.stop) == .board(commitcycle))
        #expect(crowded.stops.contains(more.stop))
    }

    // MARK: - The bodies

    @Test func eachBoardHasDotsOfItsOwnTheSameEachTime() throws {
        let boards = [commitcycle, ccApp, long]
        let dots = boards.map(OrbitLayout.signature)
        #expect(dots == boards.map(OrbitLayout.signature))
        #expect(dots.allSatisfy { $0.count == 9 && $0.contains(true) })
        #expect(Set(dots).count == boards.count)
    }
}

/// The no-break space between a number and its unit in the Studio's times.
private let nb = "\u{00A0}"
