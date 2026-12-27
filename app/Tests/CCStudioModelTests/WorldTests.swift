import CCBoardView
import CCFixtures
import Foundation
import Testing
@testable import CCStudioModel

/// The no-break space between a number and its unit in the Studio's times.
private let nb = "\u{00A0}"

/// Worlds, the foundation (CC-50): what a world shows, made from the Studio's state with the
/// room's own words, what it emits, where the person's world is kept, and how the Studio holds
/// and shows it. The states are the catalog's, at its pinned clock, locale and time zone.
@Suite @MainActor struct WorldTests {
    let context = StudioContext(
        now: StudioFixtures.now, locale: StudioFixtures.locale, timeZone: StudioFixtures.timeZone,
        links: StudioLinks(base: StudioFixtures.base)!)
    let commitcycle = StudioFixtures.commitcycle
    let ccApp = StudioFixtures.ccApp

    func state(_ name: String) throws -> StudioState {
        try #require(StudioFixtures.state(named: name))
    }

    /// The room of a board in a state, as the window would show it were the board shown, its
    /// questions among what waits (CC-67).
    func room(_ board: BoardName, in state: StudioState) -> Room {
        StudioPresenter.room(
            board, held: state.views[board], core: state.core, unheld: state.isUnheld(board), asked: state.asked.contains(board),
            rows: state.rows[board] ?? BoardView.ListRows(), context: context, exporting: state.exports[board],
            questions: QuestionPresenter.rows(state, board: board, context: context))
    }

    /// The window with its world drawn from the world's screen, whatever world the state is in:
    /// the test asks for no world drawn one room at a time, so that what any world does holds
    /// in Rooms too. The Office's own window is OfficeLayoutTests'.
    func everyBoard(_ state: StudioState) -> StudioScreen {
        StudioPresenter.screen(state, appearance: .system, context: context, worlds: World.allCases, rooms: [])
    }

    func board(_ board: BoardName, in world: WorldScreen) throws -> WorldBoard {
        try #require(world.boards.first { $0.board == board })
    }

    // MARK: - The world

    @Test func roomsIsTheWorldTheStudioHasAlwaysBeen() {
        #expect(World.rooms.rawValue == "rooms")
        #expect(World.rooms.name == "Rooms")
        #expect(World.rooms.voiceOver == "Rooms, one board at a time")
        #expect(World.allCases.first == .rooms)
        #expect(StudioState().world == .rooms)
    }

    // MARK: - What a world shows

    @Test func withNoBoardPairedAWorldShowsNoBoardAndSaysSo() throws {
        let world = WorldPresenter.screen(try state("no-board-paired"), context: context)
        #expect(world.world == .rooms)
        #expect(world.boards.isEmpty)
        #expect(world.focus == nil)
        #expect(
            world.waiting
                == WorldWaiting(count: nil, parts: nil, voiceOver: "No board is paired with this Mac", requests: [], review: []))
    }

    @Test func oneBoardReadShowsItsCountsWhatWaitsAndWhatIsWorking() throws {
        let state = StudioFixtures.read([StudioFixtures.ccAppView()], showing: ccApp)
        let world = WorldPresenter.screen(state, context: context)
        let shown = try board(ccApp, in: world)
        let room = room(ccApp, in: state)
        #expect(world.boards.count == 1)
        #expect(world.focus == ccApp)
        #expect(shown.isFocus)
        #expect(shown.name == "pow/cc-app")
        #expect(shown.read == .current)
        #expect(shown.read.worked)
        #expect(shown.lastRead == "Updated 8\(nb)s ago")
        #expect(shown.counts == room.counts)
        #expect(shown.counts?.voiceOver == "Triage 0, Todo 4, In Progress 2, In Review 1, Done 13")
        #expect(shown.boardPage == LinkRow(text: "20 tasks · Board", voiceOver: "20 tasks. Board", place: .board(ccApp)))
        // What waits: no request, and one task In Review.
        let waiting = try #require(shown.waiting)
        #expect(waiting.title == "Waiting")
        #expect(waiting.count == "1")
        #expect(waiting.requests == nil)
        #expect(waiting.items.map(\.key) == [WorldItem.Key(board: ccApp, kind: .review, id: "CC-5")])
        #expect(waiting.more == nil)
        #expect(waiting.empty == nil)
        // What is working: two tasks In Progress, each with its grant, neither waiting on the person.
        let working = try #require(shown.working)
        #expect(working.title == "In Progress")
        #expect(working.count == "2")
        #expect(working.items.map(\.task) == ["CC-14", "CC-15"])
        #expect(working.items.map(\.detail) == ["Grant · 2h 40m left", "Grant not read yet"])
        #expect(working.items.allSatisfy { $0.requests == nil && !$0.waitsOnPerson })
        #expect(world.waiting.count == "1 waiting")
        #expect(world.waiting.parts == "1 in review")
        #expect(world.waiting.voiceOver == "1 waiting, 1 in review")
        // One board: the items across every board read as the board's own.
        #expect(world.waiting.review == waiting.items)
    }

    @Test func aBoardWhoseReadFailedSaysSoInTheBoardsOwnWordsAsTheRoomDoes() throws {
        let state = try state("cannot-be-reached")
        let failed = try board(commitcycle, in: WorldPresenter.screen(state, context: context))
        let notice = try #require(room(commitcycle, in: state).notice)
        #expect(
            failed.read
                == .notice(
                    WorldNotice(
                        tone: .warning,
                        text: "Could not reach dash.commitcycle.com: this Mac could not look up its address. Showing the last good read, from 4\(nb)min ago."
                    )))
        #expect(failed.read == .notice(WorldNotice(tone: notice.tone, text: notice.text)))
        #expect(!failed.read.worked)
        // The rows are the last good read's, as the room shows them.
        #expect(failed.working?.items.count == 3)
        #expect(failed.waiting?.items.count == 4)
    }

    @Test func aBoardWhoseKeyStoppedWorkingShowsTheRoomsLineAndNoneOfItsRows() throws {
        let state = try state("not-paired")
        let world = WorldPresenter.screen(state, context: context)
        let refused = try board(commitcycle, in: world)
        #expect(
            refused.read
                == .notPaired(
                    WorldNotice(
                        tone: .danger,
                        text: "This Mac's key no longer works on pow/commitcycle: the board stopped accepting it. Pair it again to read it.")))
        #expect(refused.row.notPaired == "Not paired any more")
        #expect(refused.row.voiceOver == "pow/commitcycle, not paired any more")
        #expect(refused.counts == nil && refused.boardPage == nil && refused.waiting == nil && refused.working == nil)
        // Nothing it said before counts across every board either: pow/cc-app's one task In Review.
        #expect(world.waiting.count == "1 waiting")
        #expect(world.waiting.requests.isEmpty)
        #expect(world.waiting.review.map(\.key.board) == [ccApp])
    }

    @Test func aBoardNotReadYetShowsTheRoomsLoadingLine() throws {
        let world = WorldPresenter.screen(try state("loading"), context: context)
        let loading = try board(ccApp, in: world)
        #expect(loading.read == .loading(RoomLoading(text: "Reading pow/cc-app for the first time…", isBusy: true)))
        #expect(loading.lastRead == "Updating…")
        #expect(loading.waiting == nil && loading.working == nil && loading.counts == nil)
        #expect(world.waiting == WorldWaiting(count: nil, parts: nil, voiceOver: "Not read yet", requests: [], review: []))
        // The core stopped: the room's line, in warning.
        let stopped = try board(commitcycle, in: WorldPresenter.screen(try state("core-not-running"), context: context))
        guard case .notice(let line) = stopped.read else {
            Issue.record("the core stopped, and the world says \(stopped.read)")
            return
        }
        #expect(line.tone == .warning)
        #expect(line.text.hasPrefix("Not updating while the core is stopped."))
    }

    @Test func severalBoardsShowInTheSidebarsOrder() throws {
        let state = try state("counts")
        let world = WorldPresenter.screen(state, context: context)
        let sidebar = StudioPresenter.screen(state, appearance: .system, context: context).boards
        #expect(world.boards.map(\.board) == [ccApp, commitcycle])
        #expect(world.boards.map(\.board) == state.boards)
        #expect(world.boards.map(\.row) == sidebar)
    }

    @Test func theBoardThePersonChoseIsTheWorldsFocus() throws {
        var state = try state("counts")
        var world = WorldPresenter.screen(state, context: context)
        #expect(world.focus == commitcycle)
        #expect(world.boards.filter(\.isFocus).map(\.board) == [commitcycle])
        state.select(ccApp)
        world = WorldPresenter.screen(state, context: context)
        #expect(world.focus == ccApp)
        #expect(world.boards.filter(\.isFocus).map(\.board) == [ccApp])
        // None chosen: the first, as the sidebar has it.
        let first = WorldPresenter.screen(StudioState(paired: [commitcycle, ccApp], core: .running(version: "0.1.0")), context: context)
        #expect(first.focus == ccApp)
    }

    @Test func rowsAreCappedAsTheRoomCapsThem() throws {
        var state = try state("1500-tasks")
        var big = try board(commitcycle, in: WorldPresenter.screen(state, context: context))
        var room = room(commitcycle, in: state)
        // The tasks In Progress: the 30 rows the room lists, and the 98 it leaves out.
        let working = try #require(big.working)
        #expect(working.items.count == 30)
        #expect(working.items.count == room.inProgress?.rows.count)
        #expect(working.count == "128")
        #expect(
            working.more
                == LinkRow(
                    text: "98 more not listed here", voiceOver: "98 more In Progress, not listed here. Board", place: .board(commitcycle)))
        // What waits: the 20 requests the view holds, of 27, and the 30 tasks In Review the room lists, of 64.
        let waiting = try #require(big.waiting)
        #expect(waiting.requests == room.waiting?.requests)
        #expect(waiting.requests?.text == "27 access requests")
        #expect(waiting.items.filter { $0.kind == .request }.count == 20)
        #expect(waiting.items.filter { $0.kind == .review }.count == room.waiting?.review.count)
        #expect(waiting.items.filter { $0.kind == .review }.count == 30)
        #expect(
            waiting.more
                == LinkRow(
                    text: "34 more not listed here", voiceOver: "34 more In Review, not listed here. Board", place: .board(commitcycle)))
        // Asked for its most, the room says what the world says of the tasks it does not list.
        for _ in 0..<5 {
            state.showMore(.inProgress, of: commitcycle)
        }
        big = try board(commitcycle, in: WorldPresenter.screen(state, context: context))
        room = self.room(commitcycle, in: state)
        let most = try #require(room.inProgress?.more)
        #expect(!most.canShowMore)
        #expect(big.working?.more?.text == most.text)
        #expect(big.working?.items.count == room.inProgress?.rows.count)
    }

    @Test func whatWaitsOnThePersonAcrossEveryBoard() throws {
        let state = try state("counts")
        let world = WorldPresenter.screen(state, context: context)
        // pow/commitcycle: 2 requests and 2 tasks In Review; pow/cc-app: 1 task In Review.
        #expect(world.waiting.count == "5 waiting")
        #expect(world.waiting.count == IslandPresenter.screen(state, context: context).collapsed.count)
        #expect(world.waiting.parts == "2 requests · 3 in review")
        #expect(world.waiting.voiceOver == "5 waiting, 2 requests, 3 in review")
        #expect(world.waiting.requests.map(\.key.id) == ["REQ-88", "REQ-91"])
        // Board by board, in the sidebar's order.
        #expect(world.waiting.review.map(\.key.id) == ["CC-5", "CC-1419", "CC-1425"])
        // With two boards paired, VoiceOver reads each with its board.
        let request = try #require(world.waiting.requests.first)
        #expect(request.voiceOver == "Access request, REQ-88, write to schema, for CC-1431, 30\(nb)min ago, on pow/commitcycle")
        #expect(request.place == .requests(commitcycle))
        let own = try #require(try board(commitcycle, in: world).waiting?.items.first)
        #expect(request.voiceOver == "\(own.voiceOver), on pow/commitcycle")
        #expect(request.title == own.title && request.place == own.place && request.key == own.key)
        // Nothing waits on a board read with nothing to decide or review.
        let quiet = StudioFixtures.read(
            [
                BoardView.Snapshot(
                    board: ccApp.description, status: .ok, lastOkAt: StudioFixtures.iso(-8),
                    counts: BoardView.Counts(triage: 0, todo: 1, inProgress: 0, inReview: 0, done: 2, canceled: 0),
                    inProgress: BoardView.Rows(rows: []), inReview: BoardView.Rows(rows: []), requests: BoardView.Rows(rows: []))
            ], showing: ccApp)
        #expect(
            WorldPresenter.screen(quiet, context: context).waiting
                == WorldWaiting(count: nil, parts: nil, voiceOver: "Nothing waiting", requests: [], review: []))
    }

    @Test func aRequestShowsItsTaskAndZoneInTheIslandsWordsAndOpensTheRequests() throws {
        let world = WorldPresenter.screen(try state("counts"), context: context)
        let requests = try #require(try board(commitcycle, in: world).waiting?.items.filter { $0.kind == .request })
        let first = try #require(requests.first)
        #expect(first.key == WorldItem.Key(board: commitcycle, kind: .request, id: "REQ-88"))
        #expect(first.task == "CC-1431")
        #expect(first.title == "REQ-88 · write to schema")
        #expect(first.detail == "30\(nb)min ago")
        #expect(first.voiceOver == "Access request, REQ-88, write to schema, for CC-1431, 30\(nb)min ago")
        #expect(first.place == .requests(commitcycle))
        #expect(first.waitsOnPerson)
        #expect(requests.map(\.title) == ["REQ-88 · write to schema", "REQ-91 · write to contracts"])
    }

    @Test func aTaskInProgressSaysWhetherARequestOfItsWaitsOnThePerson() throws {
        let state = try state("counts")
        let working = try #require(try board(commitcycle, in: WorldPresenter.screen(state, context: context)).working?.items)
        let rows = try #require(room(commitcycle, in: state).inProgress?.rows)
        #expect(working.map(\.task) == ["CC-1431", "CC-1428", "CC-1440"])
        // REQ-88 waits for CC-1431, and REQ-91 for CC-1428: the room's words for one request.
        let one = LinkRow(text: "1 access request", voiceOver: "1 access request, waiting on a decision", place: .requests(commitcycle))
        #expect(working.map(\.requests) == [one, one, nil])
        #expect(working.map(\.waitsOnPerson) == [true, true, false])
        #expect(working[0].voiceOver == "\(rows[0].voiceOver), 1 access request, waiting on a decision")
        #expect(
            working[0].voiceOver
                == "CC-1431, Show a zone's risk in the task drawer, In Progress, Grant · 3h 12m left, 1 access request, waiting on a decision")
        #expect(working[2].voiceOver == rows[2].voiceOver)
        // The words are the room's row of the requests, for a board with that one request.
        var view = StudioFixtures.commitcycleView()
        view.requests = BoardView.Rows(rows: [try #require(view.requests?.rows.first)])
        #expect(StudioPresenter.requestsRow(view, context: context) == one)
    }

    /// Criterion 1: each item's words and place are the room's for the same row, in every state
    /// the catalog draws, on every board; a request's are the Island's, and its place the room's
    /// row of requests'. The sidebar's row, the last read, the counts, the Board page and the
    /// line are the room's too.
    @Test func eachItemsWordsAndPlaceAreItsRowsInTheRoom() throws {
        var compared = (working: 0, review: 0, requests: 0, questions: 0)
        for (name, state) in StudioFixtures.named {
            let world = WorldPresenter.screen(state, context: context)
            #expect(world.boards.map(\.row) == StudioPresenter.screen(state, appearance: .system, context: context).boards, "\(name)")
            for shown in world.boards {
                let board = shown.board
                let room = room(board, in: state)
                let at = "\(name), \(board)"
                #expect(shown.lastRead == room.lastRead, "\(at)")
                #expect(shown.counts == room.counts, "\(at)")
                #expect(shown.boardPage == room.boardPage, "\(at)")
                switch shown.read {
                case .current:
                    #expect(room.notice == nil && room.loading == nil, "\(at)")
                case .loading(let loading):
                    #expect(room.notice == nil && room.loading == loading, "\(at)")
                case .notice(let line), .notPaired(let line):
                    #expect(room.notice?.tone == line.tone && room.notice?.text == line.text, "\(at)")
                }
                #expect(shown.working?.title == room.inProgress?.title && shown.working?.count == room.inProgress?.count, "\(at)")
                #expect(shown.working?.empty == room.inProgress?.empty, "\(at)")
                #expect(shown.waiting?.title == room.waiting?.title && shown.waiting?.count == room.waiting?.count, "\(at)")
                #expect(shown.waiting?.empty == room.waiting?.empty && shown.waiting?.requests == room.waiting?.requests, "\(at)")

                let working = shown.working?.items ?? []
                let inProgress = room.inProgress?.rows ?? []
                #expect(working.count == inProgress.count, "\(at)")
                for (item, row) in zip(working, inProgress) {
                    #expect(item.key == WorldItem.Key(board: board, kind: .working, id: row.id), "\(at)")
                    #expect(item.task == row.id && item.title == row.title && item.plan == row.plan, "\(at), \(row.id)")
                    #expect(item.detail == row.detail && item.detailTone == row.detailTone && item.flags == row.flags, "\(at), \(row.id)")
                    #expect(item.place == row.place, "\(at), \(row.id)")
                    #expect(item.voiceOver == (item.requests.map { "\(row.voiceOver), \($0.voiceOver)" } ?? row.voiceOver), "\(at), \(row.id)")
                    if let requests = item.requests {
                        #expect(requests.place == room.waiting?.requests?.place, "\(at), \(row.id)")
                    }
                    compared.working += 1
                }

                let review = (shown.waiting?.items ?? []).filter { $0.kind == .review }
                let inReview = room.waiting?.review ?? []
                #expect(review.count == inReview.count, "\(at)")
                for (item, row) in zip(review, inReview) {
                    #expect(item.task == row.id && item.title == row.title && item.plan == row.plan, "\(at), \(row.id)")
                    #expect(item.detail == row.detail && item.detailTone == row.detailTone && item.flags == row.flags, "\(at), \(row.id)")
                    #expect(item.voiceOver == row.voiceOver && item.place == row.place && item.requests == nil, "\(at), \(row.id)")
                    compared.review += 1
                }

                let requests = (shown.waiting?.items ?? []).filter { $0.kind == .request }
                let pending = room.waiting == nil ? [] : state.views[board]?.view.requests?.rows ?? []
                #expect(requests.count == pending.count, "\(at)")
                for (item, request) in zip(requests, pending) {
                    let island = IslandPresenter.request(
                        request, board: board, at: request.createdAt.flatMap(PairingPresenter.date), context: context)
                    #expect(item.title == island.title && item.detail == island.detail && item.voiceOver == island.voiceOver, "\(at)")
                    #expect(item.place == room.waiting?.requests?.place && item.place == island.place, "\(at), \(request.id)")
                    #expect(item.task == request.taskId, "\(at), \(request.id)")
                    compared.requests += 1
                }

                // CC-67: each question is the room's row for it, apart from the items.
                let questions = shown.waiting?.questions ?? []
                let asked = room.waiting?.questions ?? []
                #expect(questions.count == asked.count, "\(at)")
                #expect((shown.waiting?.items ?? []).allSatisfy { $0.kind != .question }, "\(at)")
                for (item, row) in zip(questions, asked) {
                    #expect(item.key == WorldItem.Key(board: board, kind: .question, id: row.id), "\(at), \(row.id)")
                    #expect(item.title == row.text && item.detail == row.detail && item.voiceOver == row.voiceOver, "\(at), \(row.id)")
                    #expect(item.place == row.place && item.task == row.task ?? SessionsPresenter.noTask, "\(at), \(row.id)")
                    #expect(item.requests == nil && item.flags.isEmpty && item.plan == nil && item.waitsOnPerson, "\(at), \(row.id)")
                    compared.questions += 1
                }
            }
        }
        #expect(compared.working > 50, "\(compared)")
        #expect(compared.review > 50, "\(compared)")
        #expect(compared.requests > 20, "\(compared)")
        #expect(compared.questions == 2, "\(compared)")
    }

    // MARK: - The questions of the sessions the person started (CC-67)

    /// Every state a world is drawn in: the Studio's, the Office's, Orbit's and the Terminal's,
    /// the sessions pages', Codex's sessions among them (CC-65), and CC-67's, with the core stopped
    /// and with one board's key stopped working. One list at a time: a compiler takes the lists
    /// added in one expression too long to check.
    func everyState() -> [(name: String, state: StudioState)] {
        var stopped = QuestionFixtures.twoBoards()
        stopped.coreChanged(.stopped)
        var refused = QuestionFixtures.twoBoards()
        var notPaired = QuestionFixtures.ccAppView()
        notPaired.status = .notPaired
        refused.receive(notPaired)
        var states: [(name: String, state: StudioState)] = StudioFixtures.named.map { ("studio, \($0.name)", $0.state) }
        states += OfficeFixtures.named.map { ("office, \($0.name)", $0.state) }
        states += OrbitFixtures.all.map { ("orbit, \($0.name)", $0.state) }
        states += TerminalFixtures.all.map { ("terminal, \($0.name)", $0.state) }
        states += SessionsFixtures.named.map { ("sessions, \($0.name)", $0.state) }
        states += [
            ("questions, one board", QuestionFixtures.oneBoard()), ("questions, two boards", QuestionFixtures.twoBoards()),
            ("questions, the core stopped", stopped), ("questions, pow/cc-app not paired any more", refused),
        ]
        return states
    }

    /// Criterion 1 of CC-67, in every world: each world's own summary of what waits counts it as
    /// the Island does, the questions among it. The Office's wall, Orbit's top bar and its person,
    /// and the Terminal's top bar, its Waiting on you and its running line, at the window's
    /// smallest and at the catalog's wide size.
    @Test func eachWorldCountsWhatWaitsAsTheIslandDoesItsQuestionsAmongIt() throws {
        var questions = 0
        for (name, state) in everyState() {
            let island = IslandPresenter.screen(state, context: context)
            let world = WorldPresenter.screen(state, context: context)
            #expect(world.waiting.count == island.collapsed.count, "\(name)")
            #expect(world.waiting.total == island.boards.compactMap(\.waiting).reduce(0, +), "\(name)")
            // Each question the Island lists is one the world lists, with the room's words.
            let listed = island.boards.flatMap(\.latest).filter { $0.kind == .question }
            #expect(world.waiting.questions.map(\.key.id) == listed.map(\.key.id), "\(name)")
            #expect(world.waiting.questions.map(\.place) == listed.map(\.place), "\(name)")
            for size in [OfficeLayout.Size(width: 174, height: 154), OfficeLayout.Size(width: 294, height: 234)] {
                let own = OfficeLayout(world, size: size).own
                #expect(own.count == island.collapsed.count && own.parts == world.waiting.parts, "\(name) at \(size)")
                // What the wall counts, the papers and what the inbox says it leaves out.
                #expect(own.papers.count + (own.leftOut?.count ?? 0) == world.waiting.total, "\(name) at \(size)")
            }
            for size in [OrbitSize(width: 698, height: 559), OrbitSize(width: 1178, height: 879)] {
                let picture = OrbitLayout.picture(world, size: size, metrics: Self.orbit)
                #expect(picture.person.voiceOver == "\(OrbitPicture.you), \(world.waiting.voiceOver)", "\(name) at \(size)")
                #expect(picture.items.allSatisfy { $0.item.kind != .question }, "\(name) at \(size)")
            }
            for cells in [83, 144] {
                let grid = TerminalLayout(world, cells: cells)
                #expect(grid.summary == island.collapsed.count ?? world.waiting.voiceOver, "\(name) at \(cells)")
                #expect(grid.parts == world.waiting.parts && grid.summaryVoiceOver == world.waiting.voiceOver, "\(name) at \(cells)")
                // Waiting on you holds what the top bar counts, those the boards' views left out
                // among them, and nothing else: a Lead's session that waits is in the table alone.
                #expect(grid.waiting.count.map { "\($0) waiting" } == world.waiting.count, "\(name) at \(cells)")
                #expect(grid.waiting.lines.count + leftOut(grid.waiting.more) == world.waiting.total, "\(name) at \(cells)")
                let sessions = grid.waiting.lines.compactMap { line -> WorldSession.Key? in
                    guard case .waitingSession(let key) = line.stop else { return nil }
                    return key
                }
                let asking = world.waiting.questions.map { WorldSession.Key(board: $0.board, id: $0.key.id) }
                #expect(sessions == Array(asking.prefix(sessions.count)), "\(name) at \(cells)")
                // The running line says how many sessions need the person: the questions alone.
                let needs = world.waiting.questions.count
                #expect(grid.running != nil || needs == 0, "\(name) at \(cells)")
                if let running = grid.running {
                    let end = needs == 0 ? " running" : " running · \(needs) \(needs == 1 ? "needs" : "need") you"
                    #expect(running.hasSuffix(end), "\(name) at \(cells): \(running)")
                }
            }
            questions += world.waiting.questions.count
        }
        #expect(questions > 10, "\(questions)")
    }

    /// How many a note under a list says it leaves out: 8 for '8 more not listed here', 0 for none.
    func leftOut(_ note: TerminalLayout.Note?) -> Int {
        guard let note else { return 0 }
        return Int(String(note.text.prefix { !$0.isWhitespace }.filter { $0.isNumber })) ?? -1
    }

    /// The sizes Orbit's picture is made of, as the catalog's tests check them on the Mac.
    static let orbit = OrbitLayout.Metrics(
        margin: 16, gap: 8, bodyDisc: 40, bodyTag: OrbitSize(width: 128, height: 44), personDisc: 48,
        personTag: OrbitSize(width: 48, height: 24), item: OrbitSize(width: 80, height: 24), labelHeight: 20, letter: 8,
        labelInset: 8)

    @Test func whatWaitsAcrossEveryBoardCountsTheQuestionsAndListsEachInTheRoomsWords() throws {
        let state = QuestionFixtures.twoBoards()
        let world = WorldPresenter.screen(state, context: context)
        // pow/cc-app: a request, a task In Review and two questions; pow/commitcycle: two requests
        // and two tasks In Review. A Lead's session, one on a board not paired and one in no
        // board's checkout are none.
        #expect(world.waiting.count == "8 waiting")
        #expect(world.waiting.count == IslandPresenter.screen(state, context: context).collapsed.count)
        #expect(world.waiting.parts == "3 requests · 3 in review · 2 questions")
        #expect(world.waiting.voiceOver == "8 waiting, 3 requests, 3 in review, 2 questions")
        #expect(world.waiting.total == 8)
        #expect(world.waiting.requests.map(\.key.id) == ["REQ-12", "REQ-88", "REQ-91"])
        #expect(world.waiting.review.map(\.key.id) == ["CC-5", "CC-1419", "CC-1425"])
        // Each question, the room's words for it, newest first, read with its board before what
        // to do; each opens its session's place.
        let ids = [QuestionFixtures.permission.id, QuestionFixtures.question.id]
        #expect(world.waiting.questions.map(\.key) == ids.map { WorldItem.Key(board: ccApp, kind: .question, id: $0) })
        #expect(world.waiting.questions.map(\.task) == ["CC-65", "CC-61"])
        #expect(world.waiting.questions.map(\.title) == ["Codex sessions asks for a permission", "CC-61's session asks a question"])
        #expect(world.waiting.questions.map(\.detail) == ["40\(nb)s ago", "3\(nb)min ago"])
        #expect(
            world.waiting.questions.map(\.voiceOver) == [
                "Codex sessions asks for a permission, 40\(nb)s ago, on pow/cc-app. Answer in its terminal",
                "CC-61's session asks a question, 3\(nb)min ago, on pow/cc-app. Answer in its terminal",
            ])
        #expect(world.waiting.questions.map(\.place) == [.session(ccApp, "CC-65"), .session(ccApp, "CC-61")])
        #expect(world.waiting.questions.allSatisfy { $0.waitsOnPerson })
        // The board's own: the room's count and rows, read without the board.
        let shown = try board(ccApp, in: world)
        let room = room(ccApp, in: state)
        #expect(shown.row.waiting == "4 waiting")
        #expect(shown.waiting?.count == "4" && shown.waiting?.count == room.waiting?.count)
        #expect(shown.waiting?.items.map(\.key.id) == ["REQ-12", "CC-5"])
        #expect(shown.waiting?.questions.map(\.voiceOver) == room.waiting?.questions.map(\.voiceOver))
        #expect(
            shown.waiting?.questions.first?.voiceOver == "Codex sessions asks for a permission, 40\(nb)s ago. Answer in its terminal")
        #expect(try board(commitcycle, in: world).waiting?.questions == [])
        // One board: the questions across every board read as the board's own.
        let one = WorldPresenter.screen(QuestionFixtures.oneBoard(), context: context)
        #expect(one.waiting.count == "4 waiting" && one.waiting.parts == "1 request · 1 in review · 2 questions")
        #expect(one.waiting.questions == (try board(ccApp, in: one)).waiting?.questions)
    }

    @Test func aQuestionWithNoTaskOpensTheBoardsAgentSessionsAndNoneCountsWhileTheCoreIsStopped() throws {
        // The person's own session in pow/cc-app's checkout, on main: it waits, and binds no task.
        var view = QuestionFixtures.view
        let mine = SessionsFixtures.session(
            "7a6b5c4d-3e2f-4a1b-9c8d-7e6f5a4b3c2d", cwd: "\(SessionsFixtures.home)/code/cc-app", branch: "main", board: ccApp,
            state: .waiting, waitingFor: nil, ago: 20, pid: 49500)
        view.sessions.rows.insert(mine, at: 0)
        var state = QuestionFixtures.oneBoard()
        state.receiveSessions(view)
        let world = WorldPresenter.screen(state, context: context)
        let first = try #require(world.waiting.questions.first)
        #expect(first.key == WorldItem.Key(board: ccApp, kind: .question, id: mine.id))
        #expect(first.task == "No task" && first.title == "cc-app waits for you")
        #expect(first.place == .sessions(ccApp))
        #expect(world.waiting.count == "5 waiting" && world.waiting.parts == "1 request · 1 in review · 3 questions")
        // The core stopped: what it reported may be over, so no question counts, as in the Island.
        state.coreChanged(.stopped)
        let stopped = WorldPresenter.screen(state, context: context)
        #expect(stopped.waiting.questions.isEmpty && stopped.waiting.count == "2 waiting")
        #expect(stopped.waiting.count == IslandPresenter.screen(state, context: context).collapsed.count)
    }

    // MARK: - What a world emits

    @Test func aWorldEmitsAPlaceToOpenOrAWorldToShowAndTheStudioDoesIt() {
        let place = Place.task(commitcycle, "CC-1431")
        #expect(WorldIntent.open(place).action == .open(place))
        #expect(WorldIntent.show(.rooms).action == .showWorld(.rooms))
        let pressed = Pressed()
        let actions = StudioActions(
            open: { pressed.places.append($0) }, readAgain: { _ in pressed.others += 1 }, showPairing: { pressed.others += 1 },
            setAppearance: { _ in pressed.others += 1 }, showNotifications: { pressed.others += 1 },
            decide: { _ in pressed.others += 1 }, showMore: { _, _ in pressed.others += 1 }, copy: { _ in pressed.others += 1 },
            exportBoard: { _ in pressed.others += 1 }, compose: { _ in pressed.others += 1 }, plan: { _ in pressed.others += 1 },
            showWorld: { pressed.worlds.append($0) })
        actions.perform(WorldIntent.open(place))
        actions.perform(WorldIntent.show(.rooms))
        #expect(pressed.places == [place])
        #expect(pressed.worlds == [.rooms])
        #expect(pressed.others == 0)
    }

    // MARK: - Where the person's world is kept

    @Test func theWorldIsKeptUnderOneKeyAndOnlyThere() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorldStore(defaults: defaults)
        #expect(store.world == .rooms)
        // Read, it writes nothing.
        #expect((defaults.persistentDomain(forName: suite) ?? [:]).isEmpty)
        store.world = .rooms
        #expect(defaults.string(forKey: "world") == "rooms")
        #expect(WorldStore(defaults: defaults).world == .rooms)
        let keys = Set((defaults.persistentDomain(forName: suite) ?? [:]).keys)
        #expect(keys == ["world"])
        #expect(keys.isSubset(of: AppDefaults.owned))
        #expect(AppDefaults.world == "world")
    }

    @Test func aWorldThisBuildDoesNotKnowOrNoneReadsAsRooms() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(WorldStore(defaults: defaults).world == .rooms)
        defaults.set("no-such-world", forKey: AppDefaults.world)
        #expect(WorldStore(defaults: defaults).world == .rooms)
        // It stays for the build that knows it, until the person chooses a world here.
        #expect(defaults.string(forKey: AppDefaults.world) == "no-such-world")
        defaults.set(3, forKey: AppDefaults.world)
        #expect(WorldStore(defaults: defaults).world == .rooms)
        defaults.set(["office"], forKey: AppDefaults.world)
        #expect(WorldStore(defaults: defaults).world == .rooms)
        #expect(WorldStore(holding: .rooms).world == .rooms)
    }

    @Test func theModelOpensInTheWorldKeptKeepsTheOneChosenAndShowsIt() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("rooms", forKey: AppDefaults.world)
        let pressed = Pressed()
        let store = WorldStore(defaults: defaults)
        let model = StudioModel(
            links: StudioLinks(base: StudioFixtures.base)!, appearance: AppearanceStore(holding: .system), world: store,
            actions: StudioActions(
                open: { _ in }, readAgain: { _ in }, showPairing: {}, setAppearance: { _ in }, showWorld: { pressed.worlds.append($0) }),
            state: try state("counts"), clock: { StudioFixtures.now }, locale: StudioFixtures.locale, timeZone: StudioFixtures.timeZone)
        #expect(model.state.world == .rooms)
        #expect(model.world === store)
        model.open(.task(commitcycle, "CC-1431"))
        #expect(model.state.page != nil)
        var changes = 0
        model.onChange = { changes += 1 }
        // The switcher's press, or a world's: the store keeps it, the pages close, the app hears of it.
        model.actions.perform(WorldIntent.show(.rooms))
        #expect(store.world == .rooms)
        #expect(defaults.string(forKey: AppDefaults.world) == "rooms")
        #expect(model.state.page == nil)
        #expect(pressed.worlds == [.rooms])
        #expect(changes == 1)
        // Without a store, the state's world is kept in memory.
        #expect(StudioFixtures.model(try state("counts")).world.world == .rooms)
    }

    // MARK: - The Studio holds the world and shows it

    @Test func theStateHoldsTheWorldAndShowingOneClosesThePages() throws {
        var state = try state("counts")
        #expect(state.world == .rooms)
        state.open(.task(commitcycle, "CC-1431"))
        state.open(.requests(commitcycle))
        #expect(state.stack.count == 2)
        state.show(.rooms)
        #expect(state.world == .rooms)
        #expect(state.stack.isEmpty && state.page == nil && state.closedToRoom == nil && state.pages.isEmpty)
        #expect(state.shown == commitcycle)
    }

    @Test func withRoomsAloneNothingAPersonSeesChanges() throws {
        let states = StudioFixtures.named + PageFixtures.all
        for (name, state) in states {
            let screen = StudioPresenter.screen(state, appearance: .system, context: context, worlds: [.rooms])
            #expect(screen.world == nil && screen.worlds == nil, "\(name)")
            #expect((screen.room != nil) == (state.shown != nil), "\(name)")
            #expect((screen.empty != nil) == (state.shown == nil), "\(name)")
        }
        // This build lists Rooms and the Office (CC-55): in Rooms, the app's window shows the
        // room, and the switcher in its sidebar.
        #expect(Array(World.allCases.prefix(2)) == [.rooms, .office])
        let screen = StudioPresenter.screen(try state("counts"), appearance: .system, context: context)
        #expect(screen.worlds != nil && screen.world == nil && screen.room != nil)
    }

    @Test func theSwitcherListsTheWorldsAndShowsOnlyWhileThereAreTwoOrMore() throws {
        let state = try state("counts")
        #expect(WorldPresenter.switcher([.rooms], chosen: .rooms) == nil)
        #expect(WorldPresenter.switcher([], chosen: .rooms) == nil)
        #expect(StudioPresenter.screen(state, appearance: .system, context: context, worlds: [.rooms]).worlds == nil)
        // Two worlds or more: this build's, Rooms, the Office (CC-55), Orbit (CC-56) and the
        // Terminal (CC-63), as the app's window has them.
        let two = StudioPresenter.screen(state, appearance: .system, context: context)
        let switcher = try #require(two.worlds)
        #expect(switcher.options.map(\.world) == World.allCases)
        #expect(Array(switcher.options.map(\.name).prefix(2)) == ["Rooms", "Office"])
        #expect(Array(switcher.options.map(\.voiceOver).prefix(2)) == ["Rooms, one board at a time", "Office, every board as a room"])
        // CC-63: the Terminal last, with its VoiceOver words.
        #expect(switcher.options.map(\.name) == ["Rooms", "Office", "Orbit", "Terminal"])
        #expect(switcher.options.last?.world == .terminal)
        #expect(switcher.options.last?.voiceOver == "Terminal, every board's sessions in one table")
        #expect(switcher.options.last?.intent == .show(.terminal))
        #expect(switcher.options.map(\.intent) == World.allCases.map { WorldIntent.show($0) })
        #expect(switcher.options.map(\.isSelected) == World.allCases.map { $0 == .rooms })
        #expect(WorldSwitcher.title == "World")
        // The switcher shows; the world shown is still Rooms, its room in its place.
        #expect(two.world == nil && two.room != nil)
    }

    @Test func aWorldOtherThanRoomsTakesTheRoomsPlace() throws {
        let state = try state("counts")
        let screen = everyBoard(state)
        let rooms = StudioPresenter.screen(state, appearance: .system, context: context)
        #expect(screen.world == WorldPresenter.screen(state, context: context))
        #expect(screen.room == nil)
        #expect(screen.page == nil && screen.empty == nil)
        #expect(screen.boards == rooms.boards && screen.thisMac == rooms.thisMac)
        // With no board paired, the window says so in every world.
        let none = everyBoard(try self.state("no-board-paired"))
        #expect(none.world?.boards == [])
        #expect(none.empty == StudioPresenter.emptyRoom)
        #expect(none.room == nil)
    }

    @Test func aPageOpenedFromAWorldOpensOverItAndBackReturnsToIt() throws {
        var state = try state("counts")
        let world = try #require(everyBoard(state).world)
        let task = try #require(try board(commitcycle, in: world).working?.items.first)
        // What the world emits for the item, as the app's open does it.
        guard case .open(let place) = WorldIntent.open(task.place).action else {
            Issue.record("the item's intent opens nothing")
            return
        }
        state.open(place)
        var screen = everyBoard(state)
        let page = try #require(screen.page)
        #expect(page.place == .task(commitcycle, "CC-1431"))
        #expect(screen.world != nil && screen.room == nil)
        #expect(page.back == BackButton(text: "Back", voiceOver: "Back to Rooms"))
        // A page from the page: Back goes to the first, as over a room.
        state.open(.requests(commitcycle))
        screen = everyBoard(state)
        #expect(screen.page?.place == .requests(commitcycle))
        #expect(screen.page?.back.voiceOver == "Back to CC-1431")
        state.back()
        #expect(everyBoard(state).page?.place == place)
        state.back()
        screen = everyBoard(state)
        #expect(screen.page == nil)
        #expect(screen.world == WorldPresenter.screen(state, context: context))
        // The item that opened the page takes focus again.
        #expect(screen.focusOnReturn == place)
        #expect(state.world == .rooms)
        // In Rooms, Back on the same page names the board, as it always has.
        var rooms = try self.state("counts")
        rooms.open(place)
        #expect(StudioPresenter.screen(rooms, appearance: .system, context: context).page?.back.voiceOver == "Back to pow/commitcycle")
    }

    @Test func aPageOfAnotherBoardFromAWorldMakesItTheBoardChosen() throws {
        var state = try state("counts")
        let world = try #require(everyBoard(state).world)
        let task = try #require(try board(ccApp, in: world).working?.items.first)
        state.open(task.place)
        #expect(everyBoard(state).page?.place == .task(ccApp, "CC-14"))
        state.back()
        let back = everyBoard(state)
        #expect(back.page == nil)
        #expect(back.world?.focus == ccApp)
        #expect(back.focusOnReturn == task.place)
    }
}

/// What a test's actions were asked to do.
@MainActor private final class Pressed {
    var places: [Place] = []
    var worlds: [World] = []
    var others = 0
}
