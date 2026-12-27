import CCBoardView
import CCFixtures
import Foundation
import Testing
@testable import CCStudioModel

/// The Office (CC-55): a world right after Rooms, and where its layout puts every room, desk,
/// figure, bubble, tray and paper, and the person's own office, for no board, one, three and
/// many, for no task, one and many In Progress, within the window's size; what it counts of
/// what it leaves out; and that every control opens the place ``WorldPresenter`` gave it, with
/// the room's words for the same row. The states are the catalog's, at its pinned clock, locale
/// and time zone.
@Suite @MainActor struct OfficeLayoutTests {
    let context = OfficeFixtures.context
    let commitcycle = StudioFixtures.commitcycle
    let ccApp = StudioFixtures.ccApp
    let long = StudioFixtures.long

    /// The panel of the Studio's window at its smallest, 960 by 640 points, less the 250-point
    /// sidebar and the panel's space-3 inset: 698 by 616 points, in steps of space-1.
    static let minimum = OfficeLayout.Size(width: 174, height: 154)
    /// The same at the catalog's wide size, 1440 by 960 points: 1178 by 936 points.
    static let wide = OfficeLayout.Size(width: 294, height: 234)
    /// Sizes from the smallest window up, at the catalog's two and between them.
    static let sizes = [
        minimum, OfficeLayout.Size(width: 200, height: 170), OfficeLayout.Size(width: 240, height: 200), wide,
        OfficeLayout.Size(width: 420, height: 300),
    ]

    func state(_ name: String) throws -> StudioState {
        try #require(OfficeFixtures.state(named: name))
    }

    /// The Office's screen, through the Studio's own presenter, as the window draws it.
    func screen(_ state: StudioState) throws -> WorldScreen {
        try #require(StudioPresenter.screen(state, appearance: .system, context: context).world)
    }

    func layout(_ name: String, _ size: OfficeLayout.Size = minimum) throws -> OfficeLayout {
        OfficeLayout(try screen(try state(name)), size: size)
    }

    func room(_ board: BoardName, in layout: OfficeLayout) throws -> OfficeLayout.Room {
        try #require(layout.rooms.first { $0.id == board })
    }

    /// `state` in the Office.
    func office(_ state: StudioState) -> StudioState {
        var state = state
        state.show(.office)
        return state
    }

    // MARK: - The world

    @Test func theOfficeIsAWorldRightAfterRooms() throws {
        #expect(World.office.rawValue == "office")
        #expect(World.office.name == "Office")
        #expect(World.office.voiceOver == "Office, every board as a room")
        #expect(Array(World.allCases.prefix(2)) == [.rooms, .office])
        // The switcher shows Rooms and Office, in the app's window as it is.
        let counts = try #require(StudioFixtures.state(named: "counts"))
        let screen = StudioPresenter.screen(counts, appearance: .system, context: context)
        let switcher = try #require(screen.worlds)
        #expect(Array(switcher.options.map(\.name).prefix(2)) == ["Rooms", "Office"])
        #expect(
            Array(switcher.options.map(\.voiceOver).prefix(2)) == ["Rooms, one board at a time", "Office, every board as a room"])
        #expect(Array(switcher.options.map(\.intent).prefix(2)) == [.show(.rooms), .show(.office)])
        #expect(switcher.options.filter(\.isSelected).map(\.world) == [.rooms])
        // In the Office, the switcher says so, and the Office takes the room's place.
        let shown = StudioPresenter.screen(try state("one-board"), appearance: .system, context: context)
        #expect(shown.worlds?.options.filter(\.isSelected).map(\.world) == [.office])
        #expect(shown.world?.world == .office && shown.room == nil && shown.empty == nil)
        #expect(shown.world?.locale == StudioFixtures.locale)
        // Kept in the defaults, it opens the next window in the Office.
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        WorldStore(defaults: defaults).world = .office
        #expect(defaults.string(forKey: AppDefaults.world) == "office")
        #expect(WorldStore(defaults: defaults).world == .office)
        // Back on a page the Office opened names it.
        #expect(WorldPresenter.back(to: .office) == BackButton(text: "Back", voiceOver: "Back to Office"))
    }

    // MARK: - Rooms on one floor

    @Test func withNoBoardPairedTheOfficeHasNoRoomAndThePersonsOfficeSaysSo() throws {
        let layout = try layout(of: StudioState(core: .running(version: StudioFixtures.version)))
        #expect(layout.rooms.isEmpty)
        #expect(layout.boardsLeftOut == nil)
        #expect(layout.controls.isEmpty)
        #expect(layout.own.papers.isEmpty && layout.own.leftOut == nil)
        #expect(layout.own.empty == "No board is paired with this Mac")
        #expect(layout.own.voiceOver == "Your office, No board is paired with this Mac")
        #expect(within(layout).isEmpty, "\(within(layout))")
    }

    /// A layout of `state` in the Office, which the catalog does not draw.
    func layout(of state: StudioState, size: OfficeLayout.Size = minimum) throws -> OfficeLayout {
        OfficeLayout(try screen(office(state)), size: size)
    }

    @Test func oneBoardHasItsRoomItsDoorSignCountsDesksAndTray() throws {
        let layout = try layout("one-board")
        #expect(layout.size == Self.minimum)
        #expect(layout.rooms.map(\.id) == [commitcycle])
        #expect(layout.boardsLeftOut == nil)
        let room = try room(commitcycle, in: layout)
        // The whole floor above the person's own office, space-3 in from the panel's edges.
        #expect(room.frame == OfficeLayout.Frame(x: 3, y: 3, width: 168, height: 121))
        #expect(layout.own.frame == OfficeLayout.Frame(x: 3, y: 127, width: 168, height: 24))
        // A wide room: a low wall, the sign beside the door and the counts beside the sign.
        #expect(room.wall == OfficeLayout.Frame(x: 3, y: 3, width: 168, height: 15))
        #expect(room.door == OfficeLayout.Frame(x: 6, y: 6, width: 8, height: 12))
        #expect(room.sign.frame == OfficeLayout.Frame(x: 16, y: 5, width: 60, height: 11))
        #expect(room.counts?.frame == OfficeLayout.Frame(x: 78, y: 5, width: 90, height: 11))
        #expect(room.sign.name == "pow/commitcycle")
        #expect(room.sign.status == "Updated 12\u{00A0}s ago")
        #expect(room.sign.state == .worked)
        #expect(room.sign.place == .board(commitcycle))
        #expect(room.sign.voiceOver == "pow/commitcycle, 4 waiting, 3 working. Updated 12\u{00A0}s ago. 453 tasks. Board")
        let nb = "\u{00A0}"
        #expect(
            room.counts?.text
                == "4\(nb)Triage · 23\(nb)Todo · 3\(nb)In\(nb)Progress · 2\(nb)In\(nb)Review · 412\(nb)Done")
        #expect(room.counts?.row.voiceOver == "Triage 4, Todo 23, In Progress 3, In Review 2, Done 412")
        // A desk for each of its three tasks In Progress, in the room's order, a bubble over the
        // two whose request waits on the person.
        #expect(room.desks.map(\.item.task) == ["CC-1431", "CC-1428", "CC-1440"])
        #expect(room.desks.map { $0.bubble != nil } == [true, true, false])
        #expect(room.desks.map(\.frame.y) == [20, 20, 20])
        #expect(room.desks.map(\.frame.x) == [12, 50, 88])
        #expect(room.desks.first?.bubble?.requests.text == "1 access request")
        #expect(room.deskMore == nil && room.floorText == nil)
        // Its two tasks In Review in its tray, which says what it holds.
        let tray = try #require(room.tray)
        #expect(tray.title == "In Review")
        #expect(tray.papers.map(\.item.task) == ["CC-1419", "CC-1425"])
        #expect(tray.more == nil)
        // The person's own office: the two requests, then the two tasks In Review.
        #expect(layout.own.title == "Your office")
        #expect(layout.own.count == "4 waiting")
        #expect(layout.own.parts == "2 requests · 2 in review")
        #expect(layout.own.voiceOver == "Your office, 4 waiting, 2 requests, 2 in review")
        #expect(layout.own.papers.map(\.item.key.id) == ["REQ-88", "REQ-91", "CC-1419", "CC-1425"])
        #expect(layout.own.papers.map(\.caption) == ["commitcycle", "commitcycle", "commitcycle", "commitcycle"])
        #expect(layout.own.leftOut == nil && layout.own.empty == nil)
        // Every control, room by room in reading order.
        #expect(
            layout.controls.map(\.spot) == [
                .sign(commitcycle), .desk(key(.working, "CC-1431")), .bubble(key(.working, "CC-1431")),
                .desk(key(.working, "CC-1428")), .bubble(key(.working, "CC-1428")), .desk(key(.working, "CC-1440")),
                .paper(key(.review, "CC-1419")), .paper(key(.review, "CC-1425")), .inbox(key(.request, "REQ-88")),
                .inbox(key(.request, "REQ-91")), .inbox(key(.review, "CC-1419")), .inbox(key(.review, "CC-1425")),
            ])
        #expect(within(layout).isEmpty, "\(within(layout))")
    }

    func key(_ kind: WorldItem.Kind, _ id: String, on board: BoardName? = nil) -> WorldItem.Key {
        WorldItem.Key(board: board ?? commitcycle, kind: kind, id: id)
    }

    /// CC-67: the person's own office counts what waits as the Island does, the questions of the
    /// sessions the person started among it, and lays a paper for each question after the
    /// requests, before the tasks In Review, with the room's words for it: each opens the
    /// session's place. No room's floor or tray holds one.
    @Test func theOwnOfficeHasAPaperForEachQuestionAfterTheRequests() throws {
        let state = try state("questions")
        let screen = try screen(state)
        let questions = [QuestionFixtures.permission.id, QuestionFixtures.question.id].map { key(.question, $0, on: ccApp) }
        let wide = OfficeLayout(screen, size: Self.wide)
        #expect(wide.own.count == "8 waiting")
        #expect(wide.own.count == IslandPresenter.screen(state, context: context).collapsed.count)
        #expect(wide.own.parts == "3 requests · 3 in review · 2 questions")
        #expect(wide.own.voiceOver == "Your office, 8 waiting, 3 requests, 3 in review, 2 questions")
        // Board by board, in the sidebar's order: the requests, the questions, the tasks In Review.
        #expect(
            wide.own.papers.map(\.id) == [key(.request, "REQ-12", on: ccApp), key(.request, "REQ-88"), key(.request, "REQ-91")]
                + questions + [key(.review, "CC-5", on: ccApp), key(.review, "CC-1419"), key(.review, "CC-1425")])
        #expect(wide.own.papers.map(\.item.task) == ["CC-14", "CC-1431", "CC-1428", "CC-65", "CC-61", "CC-5", "CC-1419", "CC-1425"])
        #expect(
            wide.own.papers.map(\.caption) == [
                "cc-app", "commitcycle", "commitcycle", "cc-app", "cc-app", "cc-app", "commitcycle", "commitcycle",
            ])
        #expect(wide.own.leftOut == nil && wide.own.empty == nil)
        // A question's paper: the room's words for it, with its board, and the session's place.
        let paper = try #require(wide.own.papers.first { $0.id == questions[1] })
        #expect(paper.item.title == "CC-61's session asks a question")
        #expect(paper.item.voiceOver == "CC-61's session asks a question, 3\u{00A0}min ago, on pow/cc-app. Answer in its terminal")
        #expect(paper.item.place == .session(ccApp, "CC-61"))
        let control = try #require(wide.controls.first { $0.spot == .inbox(questions[1]) })
        #expect(control.voiceOver == paper.item.voiceOver && control.intent == .open(.session(ccApp, "CC-61")))
        // Back from the session's place gives focus back to its paper.
        #expect(wide.spot(opening: .session(ccApp, "CC-65")) == .inbox(questions[0]))
        // No room's floor or tray holds a question.
        #expect(wide.rooms.allSatisfy { room in (room.tray?.papers ?? []).allSatisfy { $0.item.kind == .review } })
        #expect(wide.rooms.allSatisfy { room in room.desks.allSatisfy { $0.item.kind == .working } })
        // At the window's smallest: four papers, and the other four counted, as everything that waits.
        let small = OfficeLayout(screen, size: Self.minimum)
        let requests = [key(.request, "REQ-12", on: ccApp), key(.request, "REQ-88"), key(.request, "REQ-91")]
        #expect(small.own.papers.map(\.id) == requests + [questions[0]])
        #expect(small.own.leftOut?.count == 4 && small.own.leftOut?.text == "4 more not listed here")
        #expect(within(small).isEmpty && within(wide).isEmpty, "\(within(small)) \(within(wide))")
    }

    @Test func threeBoardsEachHaveARoomTheBoardChosenFirst() throws {
        let state = try state("three-boards")
        let others = state.boards.filter { $0 != commitcycle }
        for size in Self.sizes {
            let layout = OfficeLayout(try screen(state), size: size)
            #expect(layout.rooms.map(\.id) == [commitcycle] + others, "\(size)")
            #expect(layout.boardsLeftOut == nil, "\(size)")
            #expect(within(layout).isEmpty, "\(size): \(within(layout))")
            // The board chosen has the largest room, and no later row holds fewer rooms.
            let areas = layout.rooms.map { $0.frame.width * $0.frame.height }
            #expect(areas.allSatisfy { $0 <= areas[0] }, "\(size): \(areas)")
        }
        // At the window's smallest, three rooms side by side; at the catalog's wide size, the
        // board chosen across the floor, the two others under it.
        let small = OfficeLayout(try screen(state), size: Self.minimum)
        #expect(small.rooms.map(\.frame.y) == [3, 3, 3])
        #expect(small.rooms.map(\.frame.width) == [54, 54, 54])
        let wide = OfficeLayout(try screen(state), size: Self.wide)
        #expect(wide.rooms.map(\.frame.y) == [3, 105, 105])
        #expect(wide.rooms.map(\.frame.width) == [288, 143, 142])
        // Choose another board in the sidebar: it comes first.
        var chosen = state
        chosen.select(ccApp)
        let again = OfficeLayout(try screen(chosen), size: Self.minimum)
        #expect(again.rooms.map(\.id) == [ccApp] + state.boards.filter { $0 != ccApp })
    }

    @Test func manyBoardsFillTheFloorAndItCountsTheBoardsItHasNoRoomFor() throws {
        let state = try state("many-boards")
        #expect(state.boards.count == 7)
        // At the window's smallest, two rooms and the count of the five others.
        let small = OfficeLayout(try screen(state), size: Self.minimum)
        #expect(small.rooms.count == 2)
        #expect(small.rooms.first?.id == commitcycle)
        let left = try #require(small.boardsLeftOut)
        #expect(left.count == 5)
        #expect(left.text == "5 more boards")
        #expect(left.detail == "Choose one in the sidebar to show it here first.")
        #expect(left.voiceOver == "5 more boards, not shown here. Choose one in the sidebar to show it here first.")
        #expect(small.rooms.allSatisfy { !$0.frame.overlaps(left.frame) })
        #expect(within(small).isEmpty, "\(within(small))")
        // At the catalog's wide size, all seven. A room of one seat keeps its desk, and counts
        // the rest on the line under it.
        let wide = OfficeLayout(try screen(state), size: Self.wide)
        #expect(wide.rooms.count == 7 && wide.boardsLeftOut == nil)
        #expect(within(wide).isEmpty, "\(within(wide))")
        let one = try room(ccApp, in: wide)
        #expect(OfficeLayout.capacity(of: one.frame) == 1)
        #expect(one.desks.map(\.item.task) == ["CC-14"])
        #expect(one.deskMore?.desk == nil && one.deskMore?.count == 1)
        #expect(one.deskMore?.row.text == "1 more not listed here" && one.deskMore?.short == "1 more")
        #expect(one.deskMore.map { $0.frame.y >= one.desks[0].frame.maxY } == true)
        // However many boards, each has a room or is counted, and every room holds a desk.
        for count in [2, 5, 12, 40] {
            let boards = (0..<count).compactMap { BoardName(tenant: "pow", repo: "board-\($0)") }
            let many = StudioFixtures.read(boards.map { quiet($0) }, showing: boards[count / 2])
            for size in Self.sizes {
                let layout = OfficeLayout(try screen(office(many)), size: size)
                #expect(layout.rooms.count + (layout.boardsLeftOut?.count ?? 0) == count, "\(count) boards at \(size)")
                #expect(layout.rooms.first?.id == boards[count / 2], "\(count) boards at \(size)")
                #expect(layout.rooms.allSatisfy { OfficeLayout.capacity(of: $0.frame) > 0 }, "\(count) boards at \(size)")
                #expect(within(layout).isEmpty, "\(count) boards at \(size): \(within(layout))")
            }
        }
    }

    /// A board with one task at work and nothing waiting.
    func quiet(_ board: BoardName) -> BoardView.Snapshot {
        BoardView.Snapshot(
            board: board.description, status: .ok, lastOkAt: StudioFixtures.iso(-8),
            counts: BoardView.Counts(triage: 0, todo: 1, inProgress: 1, inReview: 0, done: 2, canceled: 0),
            inProgress: BoardView.Rows(rows: [BoardView.InProgressTask(id: "CC-1", title: "One task", grant: .noGrant)]),
            inReview: BoardView.Rows(rows: []), requests: BoardView.Rows(rows: []))
    }

    // MARK: - Desks for no task, one and many

    @Test func aBoardWithNothingInProgressSaysSoOnItsFloor() throws {
        let layout = try layout("nothing-in-progress")
        let room = try room(ccApp, in: layout)
        #expect(room.desks.isEmpty && room.deskMore == nil)
        #expect(room.floorText?.text == "No task is In Progress.")
        #expect(room.floorText?.tone == nil)
        #expect(room.tray?.papers.map(\.item.task) == ["CC-5"])
        #expect(room.counts?.row.counts.first { $0.label == "In Progress" }?.value == "0")
        #expect(layout.controls.map(\.spot) == [.sign(ccApp), .paper(key(.review, "CC-5", on: ccApp)), .inbox(key(.review, "CC-5", on: ccApp))])
    }

    @Test func oneTaskInProgressHasOneDesk() throws {
        var view = StudioFixtures.ccAppView()
        view.inProgress = BoardView.Rows(rows: Array(view.inProgress?.rows.prefix(1) ?? []))
        view.counts = BoardView.Counts(triage: 0, todo: 4, inProgress: 1, inReview: 1, done: 13, canceled: 0)
        for size in Self.sizes {
            let layout = try layout(of: StudioFixtures.read([view], showing: ccApp), size: size)
            let room = try room(ccApp, in: layout)
            #expect(room.desks.map(\.item.task) == ["CC-14"], "\(size)")
            #expect(room.desks.first?.bubble == nil && room.deskMore == nil && room.floorText == nil, "\(size)")
            #expect(room.desks.first?.item.detail == "Grant · 2h 40m left", "\(size)")
        }
    }

    @Test func manyTasksAreCappedAndWhatTheOfficeLeavesOutIsCounted() throws {
        let screen = try screen(try state("many-capped"))
        let big = try #require(screen.boards.first { $0.board == commitcycle })
        // What the board's view left out, which the world carries for the Office to count.
        #expect(big.working?.leftOut == 98 && big.waiting?.leftOut == 34)
        for size in Self.sizes {
            let layout = OfficeLayout(screen, size: size)
            let room = try room(commitcycle, in: layout)
            let held = OfficeLayout.capacity(of: room.frame)
            // As many desks as the floor holds with its last place, which counts the rest: the
            // rows not placed and the tasks the view left out, on a line under the desks or in
            // the last seat, whichever leaves more desks.
            let more = try #require(room.deskMore, "\(size)")
            #expect(room.desks.count >= min(30, held - 1), "\(size)")
            #expect(room.desks.count + (more.desk == nil ? 0 : 1) <= held, "\(size)")
            #expect(more.count == 30 - room.desks.count + 98, "\(size)")
            #expect(more.row == OfficeLayout.more(more.count, of: .inProgress, board: commitcycle, locale: StudioFixtures.locale))
            #expect(more.row.place == .board(commitcycle))
            #expect(more.short == "\(OfficeLayout.number(more.count, StudioFixtures.locale)) more")
            // The tray, as many papers as it holds, and how many more In Review.
            let tray = try #require(room.tray)
            let trayMore = try #require(tray.more, "\(size)")
            #expect(trayMore.count == 30 - tray.papers.count + 34, "\(size)")
            #expect(trayMore.row.voiceOver == "\(trayMore.count) more In Review, not listed here. Board", "\(size)")
            // The person's own office: as many papers as it holds, and how many more wait.
            let own = layout.own
            let leftOut = try #require(own.leftOut, "\(size)")
            // Every request and task In Review that waits, less those it lists: the requests and
            // tasks the view left out among them.
            #expect(screen.waiting.total == 27 + 64 + 1)
            #expect(leftOut.count == screen.waiting.total - own.papers.count, "\(size)")
            #expect(leftOut.count == screen.waiting.requests.count + screen.waiting.review.count - own.papers.count + 7 + 34, "\(size)")
            #expect(leftOut.text == "\(OfficeLayout.number(leftOut.count, StudioFixtures.locale)) more not listed here")
            #expect(leftOut.voiceOver == "\(OfficeLayout.number(leftOut.count, StudioFixtures.locale)) more waiting, not listed here")
            #expect(within(layout).isEmpty, "\(size): \(within(layout))")
        }
        // At the window's smallest, exactly: four places, three desks and 125 more; a paper and 63 more.
        let small = OfficeLayout(screen, size: Self.minimum)
        let full = try room(commitcycle, in: small)
        #expect(full.desks.count == 3)
        #expect(
            full.deskMore?.row
                == LinkRow(
                    text: "125 more not listed here", voiceOver: "125 more In Progress, not listed here. Board",
                    place: .board(commitcycle)))
        #expect(full.tray?.more?.row.text == "63 more not listed here")
        #expect(small.own.leftOut?.text == "88 more not listed here")
        // Where the Office places every row the view holds, the last place is the room's own words.
        let wide = OfficeLayout(screen, size: OfficeLayout.Size(width: 1200, height: 900))
        let roomy = try room(commitcycle, in: wide)
        #expect(roomy.desks.count == 30)
        #expect(roomy.deskMore?.row == big.working?.more)
        #expect(roomy.deskMore?.row.text == "98 more not listed here")
    }

    @Test func theOfficeCountsAsTheRoomCounts() {
        for count in [1, 24, 1_470] {
            for list in [BoardView.GrowingList.inProgress, .inReview] {
                #expect(
                    OfficeLayout.more(count, of: list, board: commitcycle, locale: StudioFixtures.locale)
                        == WorldPresenter.more(count, of: list, board: commitcycle, context: context))
            }
        }
        #expect(OfficeLayout.more(1_470, of: .inProgress, board: commitcycle, locale: StudioFixtures.locale).text == "1,470 more not listed here")
        #expect(OfficeLayout.boardsLeftOut(1, in: OfficeLayout.Frame(x: 0, y: 0, width: 1, height: 1), locale: StudioFixtures.locale).text == "1 more board")
    }

    @Test func theSignReadsItsPartsAsSentences() {
        #expect(OfficeLayout.sentences(["pow/cc-app, not read yet", "Reading pow/cc-app for the first time…", "Board"])
            == "pow/cc-app, not read yet. Reading pow/cc-app for the first time… Board")
        #expect(OfficeLayout.sentences(["A line that ends.", "Board"]) == "A line that ends. Board")
        #expect(OfficeLayout.sentences(["One"]) == "One")
        #expect(OfficeLayout.sentences([]) == "")
    }

    // MARK: - A board whose read failed

    @Test func aBoardWhoseReadFailedSaysSoOnItsSignAndShowsItsLastGoodRead() throws {
        let layout = try layout("read-failed")
        let failed = try room(commitcycle, in: layout)
        let line =
            "Could not reach dash.commitcycle.com: this Mac could not look up its address. Showing the last good read, from 4\u{00A0}min ago."
        #expect(failed.sign.state == .failed(.warning))
        #expect(failed.sign.status == line)
        // The room's line ends with its own full stop.
        #expect(failed.sign.voiceOver == "pow/commitcycle, 4 waiting, 3 working. \(line) 453 tasks. Board")
        #expect(failed.sign.place == .board(commitcycle))
        // The rows are its last good read's, as the room shows them.
        #expect(!failed.desks.isEmpty || failed.deskMore != nil)
        #expect(failed.counts != nil)
        // The other board's read worked.
        #expect(try room(ccApp, in: layout).sign.state == .worked)
    }

    @Test func aBoardWhoseKeyStoppedWorkingHasNoRowsAndItsSignOpensNothing() throws {
        let layout = try layout("not-paired")
        let refused = try room(commitcycle, in: layout)
        #expect(refused.sign.state == .failed(.danger))
        #expect(refused.sign.status == "Not paired any more")
        #expect(refused.sign.place == nil)
        #expect(
            refused.floorText
                == OfficeLayout.FloorText(
                    frame: refused.floor.inset(2),
                    text: "This Mac's key no longer works on pow/commitcycle: the board stopped accepting it. Pair it again to read it.",
                    tone: .danger))
        #expect(refused.counts == nil && refused.desks.isEmpty && refused.tray == nil && refused.deskMore == nil)
        #expect(!layout.controls.contains { $0.spot == .sign(commitcycle) })
        #expect(refused.controls.isEmpty)
    }

    @Test func aBoardNotReadYetSaysSoOnItsSignAndItsFloor() throws {
        let layout = try layout("not-read-yet")
        let loading = try room(ccApp, in: layout)
        #expect(loading.sign.state == .notRead)
        #expect(loading.sign.status == "Updating…")
        #expect(loading.floorText?.text == "Reading pow/cc-app for the first time…")
        #expect(loading.counts == nil && loading.tray == nil && loading.desks.isEmpty)
        #expect(layout.own.empty == "Not read yet")
    }

    // MARK: - Every control opens what the world gave it

    /// Criterion 2: each desk, bubble, paper, sign and last place opens the place
    /// ``WorldPresenter`` gave it, with the room's words for the same row, in every state the
    /// catalog draws, at every size.
    @Test func everyControlOpensItsPlaceWithTheRoomsWords() throws {
        var compared = 0
        for (name, state) in OfficeFixtures.named {
            let screen = try screen(state)
            let boards = Dictionary(uniqueKeysWithValues: screen.boards.map { ($0.board, $0) })
            let items = Dictionary(
                screen.boards.flatMap { ($0.working?.items ?? []) + ($0.waiting?.items ?? []) }.map { ($0.key, $0) },
                uniquingKeysWith: { first, _ in first })
            let waiting = Dictionary(
                (screen.waiting.requests + screen.waiting.questions + screen.waiting.review).map { ($0.key, $0) },
                uniquingKeysWith: { first, _ in first })
            for size in Self.sizes {
                let layout = OfficeLayout(screen, size: size)
                let at = "\(name) at \(size)"
                #expect(Set(layout.controls.map(\.spot)).count == layout.controls.count, "\(at): a spot twice")
                for control in layout.controls {
                    #expect(control.intent == .open(control.place), "\(at)")
                    switch control.spot {
                    case .sign(let board):
                        let page = try #require(boards[board]?.boardPage, "\(at)")
                        #expect(control.place == page.place, "\(at)")
                        #expect(control.voiceOver.hasSuffix(page.voiceOver), "\(at)")
                        #expect(control.voiceOver.hasPrefix(boards[board]?.row.voiceOver ?? "-"), "\(at)")
                    case .desk(let key), .paper(let key):
                        let item = try #require(items[key], "\(at): \(key)")
                        #expect(control.voiceOver == item.voiceOver && control.place == item.place, "\(at): \(key)")
                    case .bubble(let key):
                        let requests = try #require(items[key]?.requests, "\(at): \(key)")
                        #expect(control.voiceOver == requests.voiceOver && control.place == requests.place, "\(at): \(key)")
                        #expect(control.place == .requests(key.board), "\(at): \(key)")
                    case .inbox(let key):
                        let item = try #require(waiting[key], "\(at): \(key)")
                        #expect(control.voiceOver == item.voiceOver && control.place == item.place, "\(at): \(key)")
                    case .more(let board, _):
                        #expect(control.place == .board(board), "\(at)")
                        #expect(control.voiceOver.hasSuffix("not listed here. Board"), "\(at): \(control.voiceOver)")
                    }
                    compared += 1
                }
                #expect(within(layout).isEmpty, "\(at): \(within(layout))")
            }
        }
        #expect(compared > 300, "\(compared)")
    }

    /// Criterion 2: the keyboard goes room by room, and in each room in reading order, row by
    /// row from the top, left to right: the sign, each desk and then its bubble, the desks'
    /// last place, the tray's papers and the tray's last place.
    @Test func eachRoomsControlsAreInReadingOrder() throws {
        for (name, state) in OfficeFixtures.named {
            for size in Self.sizes {
                let layout = OfficeLayout(try screen(state), size: size)
                for room in layout.rooms {
                    let order = room.controls.map(\.frame)
                    let read = order.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
                    #expect(order == read, "\(name) at \(size), \(room.id)")
                    #expect(room.controls.allSatisfy { room.frame.contains($0.frame) }, "\(name) at \(size), \(room.id)")
                }
                let own = layout.own.papers.map(\.frame)
                #expect(own == own.sorted { ($0.y, $0.x) < ($1.y, $1.x) }, "\(name) at \(size)")
                #expect(layout.controls.map(\.spot) == layout.rooms.flatMap { $0.controls.map(\.spot) } + layout.own.papers.map { .inbox($0.id) })
            }
        }
    }

    @Test func focusGoesBackToTheControlThatOpenedThePage() throws {
        let layout = try layout("one-board")
        #expect(layout.spot(opening: .task(commitcycle, "CC-1428")) == .desk(key(.working, "CC-1428")))
        #expect(layout.spot(opening: .task(commitcycle, "CC-1419")) == .paper(key(.review, "CC-1419")))
        // The board's access requests: the first bubble, which opens them.
        #expect(layout.spot(opening: .requests(commitcycle)) == .bubble(key(.working, "CC-1431")))
        #expect(layout.spot(opening: .board(commitcycle)) == .sign(commitcycle))
        #expect(layout.spot(opening: nil) == nil)
        #expect(layout.spot(opening: .zones(commitcycle)) == nil)
    }

    /// Through the app's own state and presenter: a desk opens its task's page over the Office,
    /// whose Back names the Office, and Back shows the Office again with focus for the desk.
    /// A desk of another board makes that board the one chosen, whose room then comes first.
    @Test func aPageOpenedFromTheOfficeOpensOverItAndBackReturnsToTheDesk() throws {
        var state = try state("read-failed")
        let first = try layout("read-failed")
        let desk = try #require(try room(commitcycle, in: first).desks.first { $0.item.task == "CC-1428" })
        let control = try #require(first.controls.first { $0.spot == .desk(desk.id) })
        guard case .open(let place) = control.intent else {
            Issue.record("the desk opens nothing")
            return
        }
        state.open(place)
        let page = StudioPresenter.screen(state, appearance: .system, context: context)
        #expect(page.page?.place == .task(commitcycle, "CC-1428"))
        #expect(page.page?.back == BackButton(text: "Back", voiceOver: "Back to Office"))
        #expect(page.world != nil && page.room == nil)
        state.back()
        let back = StudioPresenter.screen(state, appearance: .system, context: context)
        let world = try #require(back.world)
        #expect(back.page == nil && world.world == .office)
        #expect(back.focusOnReturn == place)
        #expect(OfficeLayout(world, size: Self.minimum).spot(opening: back.focusOnReturn) == .desk(key(.working, "CC-1428")))
        // A desk of pow/cc-app: its board is chosen, and its room comes first after Back.
        let other = try #require(try room(ccApp, in: first).desks.first)
        state.open(other.item.place)
        state.back()
        let chosen = try screen(state)
        #expect(chosen.focus == ccApp)
        #expect(OfficeLayout(chosen, size: Self.minimum).rooms.map(\.id) == [ccApp, commitcycle])
        #expect(OfficeLayout(chosen, size: Self.minimum).spot(opening: other.item.place) == .desk(other.id))
    }

    @Test func theSameScreenAtTheSameSizeLaysOutTheSame() throws {
        for (name, state) in OfficeFixtures.named {
            let screen = try screen(state)
            for size in Self.sizes {
                #expect(OfficeLayout(screen, size: size) == OfficeLayout(screen, size: size), "\(name) at \(size)")
            }
        }
    }

    /// Criterion 1: every state the catalog draws, at every size, inside the window.
    @Test func everythingLiesWithinTheWindowsSizeAndNothingOverlaps() throws {
        for (name, state) in OfficeFixtures.named {
            for size in Self.sizes {
                let layout = OfficeLayout(try screen(state), size: size)
                #expect(within(layout).isEmpty, "\(name) at \(size): \(within(layout))")
            }
        }
        // Even a floor smaller than the smallest window keeps everything inside it.
        let tiny = OfficeLayout(try screen(try state("three-boards")), size: OfficeLayout.Size(width: 40, height: 30))
        #expect(tiny.rooms.isEmpty)
        #expect(tiny.boardsLeftOut?.count == 3)
        #expect(within(tiny).isEmpty, "\(within(tiny))")
    }

    // MARK: - Checks

    /// What lies outside the scene, outside its room or its desk, or over another of its kind.
    func within(_ layout: OfficeLayout) -> [String] {
        let scene = OfficeLayout.Frame(x: 0, y: 0, width: layout.size.width, height: layout.size.height)
        var faults: [String] = []
        func inside(_ frame: OfficeLayout.Frame, _ outer: OfficeLayout.Frame, _ what: String) {
            if !outer.contains(frame) { faults.append("\(what) \(frame) outside \(outer)") }
        }
        func apart(_ frames: [OfficeLayout.Frame], _ what: String) {
            for (index, frame) in frames.enumerated() {
                for other in frames[(index + 1)...] where frame.overlaps(other) {
                    faults.append("\(what): \(frame) over \(other)")
                }
            }
        }
        let cells = layout.rooms.map(\.frame) + (layout.boardsLeftOut.map { [$0.frame] } ?? [])
        apart(cells + [layout.own.frame], "rooms")
        cells.forEach { inside($0, scene, "a room") }
        inside(layout.own.frame, scene, "the own office")
        for room in layout.rooms {
            for part in [room.wall, room.floor, room.door, room.sign.frame] + (room.counts.map { [$0.frame] } ?? []) {
                inside(part, room.frame, "\(room.id)'s wall or floor")
            }
            apart([room.door, room.sign.frame] + (room.counts.map { [$0.frame] } ?? []), "\(room.id)'s wall")
            for desk in room.desks {
                inside(desk.frame, room.floor, "\(desk.id)")
                for part in [desk.figure, desk.desk, desk.plate] + (desk.bubble.map { [$0.frame] } ?? []) {
                    inside(part, desk.frame, "a part of \(desk.id)")
                }
                apart([desk.plate, desk.figure] + (desk.bubble.map { [$0.frame] } ?? []), "\(desk.id)'s figure, plate and bubble")
            }
            var places = room.desks.map(\.frame)
            if let more = room.deskMore { places.append(more.frame) }
            if let tray = room.tray {
                inside(tray.frame, room.floor, "\(room.id)'s tray")
                places.append(tray.frame)
                var slots = [tray.label] + tray.papers.map(\.frame)
                if let more = tray.more { slots.append(more.frame) }
                slots.forEach { inside($0, tray.frame, "\(room.id)'s tray") }
                apart(slots, "\(room.id)'s tray")
            }
            if let text = room.floorText { inside(text.frame, room.floor, "\(room.id)'s floor words") }
            if let more = room.deskMore { inside(more.frame, room.floor, "\(room.id)'s last place") }
            apart(places, "\(room.id)'s floor")
        }
        let own = layout.own
        for part in [own.wall, own.floor, own.heading, own.figure, own.desk, own.inbox] {
            inside(part, own.frame, "the own office's part")
        }
        var slots = own.papers.map(\.frame)
        if let leftOut = own.leftOut { slots.append(leftOut.frame) }
        slots.forEach { inside($0, own.inbox, "the inbox") }
        apart(slots, "the inbox")
        return faults
    }
}
