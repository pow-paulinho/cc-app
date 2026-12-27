import CCBoardView
import CCFixtures
import Foundation
import Testing
@testable import CCStudioModel

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The Island (CC-28, criterion 1): what it shows collapsed and opened, from the Studio's own
/// state, under the fixtures' clock and locale; that it counts as CC's menu does; what its
/// pointer and keys do; where it sits and the shape it takes on a screen with a notch and on one
/// without, and how it moves between shapes (CC-78, criterion 1); and its setting, kept in the
/// app's defaults.
@MainActor
@Suite struct IslandTests {
    let context = IslandFixtures.context
    let commitcycle = StudioFixtures.commitcycle
    let ccApp = StudioFixtures.ccApp
    let noBreak = StudioPresenter.noBreak

    func screen(_ state: StudioState) -> IslandScreen {
        IslandPresenter.screen(state, context: context)
    }

    func board(_ screen: IslandScreen, _ name: BoardName) throws -> IslandBoard {
        try #require(screen.boards.first { $0.board == name })
    }

    func studio(_ name: String) throws -> StudioState {
        try #require(StudioFixtures.state(named: name))
    }

    // MARK: - Counts

    @Test func eachBoardSaysWhatWaitsAndWhatIsWorkedOnAndTheCollapsedIslandAddsThemUp() throws {
        let island = screen(try studio("counts"))
        // In the Studio's order, as the menu lists them.
        #expect(island.boards.map(\.board) == [ccApp, commitcycle])
        let app = try board(island, ccApp)
        #expect(app.header.title == "pow/cc-app")
        #expect(app.header.detail == "1 waiting · 2 working")
        #expect(app.waiting == 1)
        let cc = try board(island, commitcycle)
        // Two access requests and two tasks In Review; three In Progress.
        #expect(cc.header.detail == "4 waiting · 3 working")
        #expect(cc.waiting == 4)
        #expect(island.collapsed.count == "5 waiting")
        #expect(island.collapsed.voiceOver == "CC, 5 waiting")
        // The wing beside the notch says the number alone (CC-78).
        #expect(island.collapsed.glance == "5")
        #expect(island.empty == nil)
        // Each board's row opens its room, and VoiceOver reads it as the menu does.
        #expect(cc.header.place == .room(commitcycle))
        #expect(cc.header.voiceOver == "pow/commitcycle, 4 waiting, 3 working")
        #expect(cc.status == nil && app.status == nil)
    }

    @Test func aBoardOfThousandsCountsInTheLocalesDigits() throws {
        let island = screen(try studio("1500-tasks"))
        let cc = try board(island, commitcycle)
        // 27 access requests and 64 tasks In Review; 128 In Progress.
        #expect(cc.header.detail == "91 waiting · 128 working")
        #expect(island.collapsed.count == "92 waiting")
        #expect(island.collapsed.glance == "92")
        var big = StudioFixtures.commitcycleView()
        big.counts = BoardView.Counts(triage: 0, todo: 0, inProgress: 2_300, inReview: 1_468, done: 0, canceled: 0)
        let thousands = screen(StudioFixtures.read([big], showing: commitcycle))
        #expect(try board(thousands, commitcycle).header.detail == "1,470 waiting · 2,300 working")
        #expect(thousands.collapsed.count == "1,470 waiting")
        // The wing has room for three digits: past 999 it says so (CC-78). VoiceOver and the
        // board's row say the whole count.
        #expect(thousands.collapsed.glance == "999+")
        #expect(thousands.collapsed.voiceOver == "CC, 1,470 waiting")
        big.counts = BoardView.Counts(triage: 0, todo: 0, inProgress: 0, inReview: 997, done: 0, canceled: 0)
        #expect(screen(StudioFixtures.read([big], showing: commitcycle)).collapsed.glance == "999")
        big.counts = BoardView.Counts(triage: 0, todo: 0, inProgress: 0, inReview: 998, done: 0, canceled: 0)
        #expect(screen(StudioFixtures.read([big], showing: commitcycle)).collapsed.glance == "999+")
    }

    @Test func theMenuAndTheIslandNeverDisagreeInAnyStateOfTheStudio() throws {
        for (name, state) in StudioFixtures.named {
            let island = screen(state)
            let menu = MenuPresenter.screen(state, keyed: state.boards, context: context)
            #expect(island.boards.map(\.board) == menu.sections.map(\.board), "\(name)")
            var total = 0
            var counted = false
            for (part, section) in zip(island.boards, menu.sections) {
                #expect(part.header.voiceOver == section.header.voiceOver, "\(name), \(part.board)")
                #expect(part.status == section.status, "\(name), \(part.board)")
                #expect((part.header.detail != nil) == (section.parts != nil), "\(name), \(part.board)")
                if let detail = part.header.detail {
                    // The menu's row says the same counts after the board's name.
                    #expect(section.header.text == "\(part.board) · \(detail)", "\(name), \(part.board)")
                }
                if let waiting = part.waiting {
                    total += waiting
                    counted = true
                }
            }
            #expect(island.collapsed.count == (counted && total > 0 ? "\(total) waiting" : nil), "\(name)")
            // The wing shows a number exactly while something waits (CC-78).
            #expect((island.collapsed.glance == nil) == (island.collapsed.count == nil), "\(name)")
        }
    }

    // MARK: - The newest request and hand-in

    @Test func eachBoardShowsItsNewestRequestAndHandInNewestFirstWithTheirAge() throws {
        let island = screen(try studio("counts"))
        let cc = try board(island, commitcycle)
        // CC-1425 was updated in review 26 minutes ago, after both requests were made, 30
        // minutes ago: REQ-88, first of the two the core lists newest first.
        #expect(cc.latest.map(\.kind) == [.handIn, .request])
        #expect(cc.latest.map(\.title) == ["CC-1425 · Hand-in notes keep their headings in review", "REQ-88 · write to schema"])
        #expect(cc.latest.map(\.detail) == ["26\(noBreak)min ago", "30\(noBreak)min ago"])
        #expect(cc.latest.map(\.voiceOver) == [
            "Hand-in, CC-1425, Hand-in notes keep their headings in review, In Review, 26\(noBreak)min ago",
            "Access request, REQ-88, write to schema, for CC-1431, 30\(noBreak)min ago",
        ])
        // A hand-in opens its task; a request, the board's access requests, where it waits.
        #expect(cc.latest.map(\.place) == [.task(commitcycle, "CC-1425"), .requests(commitcycle)])
        // pow/cc-app has no request: its one task In Review.
        let app = try board(island, ccApp)
        // Its title cut as the menu cuts it; VoiceOver reads it whole.
        #expect(app.latest.map(\.title) == ["CC-5 · Pair this Mac with a board: a code the person t…"])
        #expect(app.latest.first?.voiceOver.contains("a code the person types in the console") == true)
        #expect(app.latest.map(\.detail) == ["3\(noBreak)h ago"])
        // Up and Down go through every row, board by board.
        #expect(island.rows.map(\.key.id) == ["", "CC-5", "", "CC-1425", "REQ-88"])
    }

    func request(_ id: String, at seconds: TimeInterval?) -> BoardView.AccessRequest {
        BoardView.AccessRequest(
            id: id, taskId: "CC-1", zoneId: "schema", mode: .write, reason: "The task writes there.", alternative: "None.",
            requestedBy: "agent@example.com", createdAt: seconds.map(StudioFixtures.iso))
    }

    func review(_ id: String, at seconds: TimeInterval?) -> BoardView.ReviewTask {
        BoardView.ReviewTask(id: id, title: "Task \(id)", updatedAt: seconds.map(StudioFixtures.iso))
    }

    func latest(requests: [BoardView.AccessRequest], reviews: [BoardView.ReviewTask]) -> [String] {
        var view = StudioFixtures.ccAppView()
        view.requests = BoardView.Rows(rows: requests)
        view.inReview = BoardView.Rows(rows: reviews)
        view.counts = nil
        return IslandPresenter.latest(view, board: ccApp, context: context).map(\.key.id)
    }

    @Test func theNewestOfEachListIsTheOneWithTheLatestTimeAndTheNewerOfTheTwoComesFirst() {
        // A request newer than the hand-in comes first.
        #expect(latest(requests: [request("REQ-2", at: -60)], reviews: [review("CC-9", at: -600)]) == ["REQ-2", "CC-9"])
        #expect(latest(requests: [request("REQ-2", at: -600)], reviews: [review("CC-9", at: -60)]) == ["CC-9", "REQ-2"])
        // The newest of a list, even out of the core's order.
        #expect(
            latest(requests: [request("REQ-1", at: -900), request("REQ-3", at: -30)], reviews: [review("CC-7", at: -700), review("CC-8", at: -40)])
                == ["REQ-3", "CC-8"])
        // A row with a time beats one without; with neither, the first the core lists.
        #expect(latest(requests: [request("REQ-1", at: nil), request("REQ-2", at: -60)], reviews: []) == ["REQ-2"])
        #expect(latest(requests: [request("REQ-1", at: nil), request("REQ-2", at: nil)], reviews: []) == ["REQ-1"])
        // An undated request goes after a dated hand-in; with neither dated, the request first.
        #expect(latest(requests: [request("REQ-1", at: nil)], reviews: [review("CC-9", at: -60)]) == ["CC-9", "REQ-1"])
        #expect(latest(requests: [request("REQ-1", at: -60)], reviews: [review("CC-9", at: nil)]) == ["REQ-1", "CC-9"])
        #expect(latest(requests: [request("REQ-1", at: nil)], reviews: [review("CC-9", at: nil)]) == ["REQ-1", "CC-9"])
        // At the same time, the request first.
        #expect(latest(requests: [request("REQ-1", at: -60)], reviews: [review("CC-9", at: -60)]) == ["REQ-1", "CC-9"])
        // Nothing waits: no row.
        #expect(latest(requests: [], reviews: []) == [])
        // An undated row says no age.
        var view = StudioFixtures.ccAppView()
        view.requests = BoardView.Rows(rows: [request("REQ-1", at: nil)])
        view.inReview = BoardView.Rows(rows: [])
        let row = IslandPresenter.latest(view, board: ccApp, context: context).first
        #expect(row?.detail == nil)
        #expect(row?.voiceOver == "Access request, REQ-1, write to schema, for CC-1")
    }

    // MARK: - No board, a board offline, nothing waiting

    @Test func withNoBoardPairedTheIslandSaysSoAndHasNoRow() throws {
        let island = screen(try studio("no-board-paired"))
        #expect(island.boards.isEmpty && island.rows.isEmpty)
        #expect(island.collapsed.count == nil && island.collapsed.glance == nil)
        #expect(island.collapsed.voiceOver == "CC, no board is paired")
        #expect(island.empty == StudioPresenter.emptyRoom.title)
    }

    @Test func aBoardThatCannotBeReachedKeepsItsLastGoodReadAndSaysWhy() throws {
        let island = screen(try studio("cannot-be-reached"))
        let cc = try board(island, commitcycle)
        let read = MenuPresenter.clockTime(StudioFixtures.now.addingTimeInterval(-4 * 60), context: context)
        #expect(cc.status == "Cannot be reached · last good read at \(read)")
        // Its counts and rows are those of its last good read, four minutes ago, as the menu's.
        #expect(cc.header.detail == "4 waiting · 3 working")
        #expect(cc.latest.map(\.kind) == [.handIn, .request])
        #expect(island.collapsed.count == "5 waiting")
    }

    @Test func aBoardThatNoLongerTakesTheKeyCountsForNothingAndShowsNoRow() throws {
        let island = screen(try studio("not-paired"))
        let cc = try board(island, commitcycle)
        #expect(cc.header.detail == nil && cc.latest.isEmpty && cc.waiting == nil)
        #expect(cc.status == "\(StudioPresenter.notPairedWords) · pair it again to read it")
        #expect(cc.header.voiceOver == "pow/commitcycle, not paired any more")
        // Only pow/cc-app's one task In Review waits.
        #expect(island.collapsed.count == "1 waiting")
    }

    @Test func aBoardNotReadYetHasNoCountsAndTheCollapsedIslandSaysSo() throws {
        let island = screen(try studio("loading"))
        let app = try board(island, ccApp)
        #expect(app.header.detail == nil && app.latest.isEmpty)
        #expect(app.status == "Reading for the first time…")
        #expect(island.collapsed.count == nil && island.collapsed.glance == nil)
        #expect(island.collapsed.voiceOver == "CC, not read yet")
    }

    @Test func withNothingWaitingTheCollapsedIslandShowsTheMarkAloneAndEachBoardItsCounts() throws {
        let fixture = try #require(IslandFixtures.state(named: "opened-nothing-waiting"))
        let island = IslandFixtures.screen(fixture)
        #expect(island.collapsed.count == nil && island.collapsed.glance == nil)
        #expect(island.collapsed.voiceOver == "CC, nothing waiting")
        let app = try board(island, ccApp)
        #expect(app.header.detail == "0 waiting · 2 working")
        #expect(app.latest.isEmpty)
        #expect(island.rows.count == 1)
    }

    @Test func theCatalogDrawsCollapsedAndOpenedWithOneBoardThreeBoardsAndNothingWaiting() throws {
        let names = IslandFixtures.all.map(\.name)
        #expect(Set(names).count == names.count)
        for size in ["one-board", "three-boards", "nothing-waiting"] {
            let collapsed = try #require(IslandFixtures.state(named: "collapsed-\(size)"))
            let opened = try #require(IslandFixtures.state(named: "opened-\(size)"))
            #expect(!collapsed.island.isOpen && opened.island.isOpen, "\(size)")
        }
        #expect(IslandFixtures.screen(try #require(IslandFixtures.state(named: "opened-one-board"))).boards.count == 1)
        #expect(IslandFixtures.screen(try #require(IslandFixtures.state(named: "opened-three-boards"))).boards.count == 3)
        let keyboard = try #require(IslandFixtures.state(named: "opened-from-the-keyboard"))
        #expect(keyboard.island.takesKeyboard)
        #expect(keyboard.island.selected == IslandFixtures.screen(keyboard).rows.first?.key)
    }

    /// CC-78: the catalog draws the Island closed with nothing waiting, closed with a count and
    /// open at a MacBook's notch, CC-67's questions among them, and the same three on a display
    /// without one.
    @Test func theCatalogDrawsEachFormWithANotchAndWithout() throws {
        func form(_ name: String) throws -> (IslandGeometry.Form, Bool) {
            let fixture = try #require(IslandFixtures.state(named: name), "\(name)")
            let form = IslandPlacement.form(of: IslandFixtures.screen(fixture), state: fixture.island)
            return (form, IslandPlacement.notch(on: fixture.display) != nil)
        }
        #expect(try form("collapsed-nothing-waiting") == (.notchAlone, true))
        #expect(try form("collapsed-one-board") == (.glance, true))
        #expect(try form("opened-one-board") == (.open, true))
        #expect(try form("collapsed-with-questions") == (.glance, true))
        #expect(try form("opened-with-questions") == (.open, true))
        #expect(try form("no-notch-collapsed-nothing-waiting") == (.notchAlone, false))
        #expect(try form("no-notch-collapsed-one-board") == (.glance, false))
        #expect(try form("no-notch-opened-one-board") == (.open, false))
        // Every other state is drawn at the notch.
        let flat = IslandFixtures.all.filter { IslandPlacement.notch(on: $0.display) == nil }.map(\.name)
        #expect(flat == ["no-notch-collapsed-nothing-waiting", "no-notch-collapsed-one-board", "no-notch-opened-one-board"])
    }

    // MARK: - The model

    final class Opened {
        var places: [Place] = []
        var changes = 0
    }

    /// The Studio's state, which a test changes under the model.
    final class Held {
        var state: StudioState

        init(_ state: StudioState) {
            self.state = state
        }
    }

    func model(_ state: StudioState, _ opened: Opened) -> IslandModel {
        let context = self.context
        let model = IslandModel(screen: { IslandPresenter.screen(state, context: context) }, open: { opened.places.append($0) })
        model.onChange = { opened.changes += 1 }
        return model
    }

    @Test func thePointerOpensItWithoutTheKeyboardAndAClickHasItTakeTheKeyboard() throws {
        let opened = Opened()
        let island = model(try studio("counts"), opened)
        #expect(!island.state.isOpen)
        island.open(.hover)
        #expect(island.state == IslandState(isOpen: true, openedBy: .hover))
        #expect(!island.state.takesKeyboard)
        // A click on the Island the pointer opened: it takes the keyboard, no row chosen.
        island.toggle()
        #expect(island.state.isOpen && island.state.openedBy == .click && island.state.takesKeyboard)
        #expect(island.state.selected == nil)
        // A click on its top again closes it.
        island.toggle()
        #expect(island.state == IslandState())
        // A click on the collapsed Island opens it with the keyboard.
        island.toggle()
        #expect(island.state.takesKeyboard)
        #expect(opened.changes == 4)
        #expect(opened.places.isEmpty)
    }

    @Test func theShortcutOpensItWithTheFirstRowChosenAndUpAndDownMoveTheChoice() throws {
        let opened = Opened()
        let island = model(try studio("counts"), opened)
        let rows = island.screen.rows.map(\.key)
        island.open(.keyboard)
        #expect(island.state.openedBy == .keyboard && island.state.selected == rows.first)
        island.move(.up)
        #expect(island.state.selected == rows.first)
        for _ in 0..<10 {
            island.move(.down)
        }
        #expect(island.state.selected == rows.last)
        island.move(.up)
        #expect(island.state.selected == rows[rows.count - 2])
        // The shortcut again keeps the row chosen, and the Island open: it never closes it.
        let changes = opened.changes
        island.open(.keyboard)
        #expect(island.state.isOpen && island.state.selected == rows[rows.count - 2])
        #expect(opened.changes == changes + 1)
        // Opened by a click, Down chooses the first row.
        island.close()
        island.open(.click)
        island.move(.down)
        #expect(island.state.selected == rows.first)
    }

    @Test func returnOrAClickOpensTheRowsPageInTheAppAndClosesTheIsland() throws {
        let opened = Opened()
        let island = model(try studio("counts"), opened)
        island.open(.keyboard)
        island.move(.down)
        island.openSelected()
        #expect(opened.places == [.task(ccApp, "CC-5")])
        #expect(!island.state.isOpen)
        // A click on a row, the Island opened by the pointer.
        island.open(.hover)
        island.open(IslandRow.Key(board: commitcycle, kind: .request, id: "REQ-88"))
        #expect(opened.places == [.task(ccApp, "CC-5"), .requests(commitcycle)])
        #expect(!island.state.isOpen)
        // A row it does not show opens nothing; Return with no row chosen, nothing.
        island.open(.click)
        island.open(IslandRow.Key(board: commitcycle, kind: .request, id: "REQ-1"))
        island.openSelected()
        #expect(opened.places.count == 2)
        #expect(island.state.isOpen)
    }

    @Test func escapeMovingAwayOrAClickElsewhereClosesIt() throws {
        let opened = Opened()
        let island = model(try studio("counts"), opened)
        island.open(.hover)
        island.pointerLeft()
        #expect(!island.state.isOpen)
        island.open(.keyboard)
        island.close()
        #expect(island.state == IslandState())
        // Closed already: nothing changes.
        let changes = opened.changes
        island.close()
        island.pointerLeft()
        island.move(.down)
        #expect(opened.changes == changes)
        #expect(island.state == IslandState())
    }

    @Test func aChangeOfTheStudioDrawsTheOpenIslandAgainAndLetsGoOfARowItNoLongerShows() throws {
        let opened = Opened()
        let held = Held(try studio("counts"))
        let context = self.context
        let island = IslandModel(
            screen: { IslandPresenter.screen(held.state, context: context) }, open: { opened.places.append($0) })
        island.onChange = { opened.changes += 1 }
        // Closed, the glance is drawn again for the first change, then only when what it shows
        // changes (CC-78).
        island.studioChanged()
        #expect(opened.changes == 1)
        island.studioChanged()
        #expect(opened.changes == 1)
        island.open(.keyboard)
        island.move(.down)
        #expect(island.state.selected?.id == "CC-5")
        island.studioChanged()
        #expect(opened.changes == 4)
        // pow/cc-app is unpaired: the row chosen, its task, goes with it, and the first row is chosen.
        held.state.pair([commitcycle])
        held.state.remove(ccApp.description)
        island.studioChanged()
        #expect(island.state.selected == island.screen.rows.first?.key)
        #expect(island.state.selected?.board == commitcycle)
        // Opened by a click, a row that goes is let go of.
        island.close()
        island.open(.click)
        island.move(.down)
        island.move(.down)
        island.move(.down)
        #expect(island.state.selected?.id == "REQ-88")
        var view = StudioFixtures.commitcycleView()
        view.requests = BoardView.Rows(rows: [])
        held.state.receive(view)
        island.studioChanged()
        #expect(island.state.selected == nil)
    }

    /// CC-78: closed, the Island draws its glance again as what waits changes, so that the wings
    /// beside the notch come as something starts to wait and go once nothing does; a change of
    /// the Studio that leaves the glance as it was draws nothing.
    @Test func closedTheGlanceIsDrawnAgainWhenWhatWaitsChanges() throws {
        let opened = Opened()
        let held = Held(try studio("counts"))
        let context = self.context
        let island = IslandModel(
            screen: { IslandPresenter.screen(held.state, context: context) }, open: { opened.places.append($0) })
        island.onChange = { opened.changes += 1 }
        island.studioChanged()
        #expect(opened.changes == 1)
        #expect(island.screen.collapsed.glance == "5")
        // A read that changes nothing it counts.
        held.state.receive(StudioFixtures.commitcycleView())
        island.studioChanged()
        #expect(opened.changes == 1)
        // pow/commitcycle's two requests are decided: three things wait, not five.
        var view = StudioFixtures.commitcycleView()
        view.requests = BoardView.Rows(rows: [])
        held.state.receive(view)
        island.studioChanged()
        #expect(island.screen.collapsed.glance == "3")
        #expect(opened.changes == 2)
        // Nothing is paired any more: the notch alone, drawn once.
        held.state.remove(ccApp.description)
        held.state.remove(commitcycle.description)
        island.studioChanged()
        #expect(island.screen.collapsed.glance == nil)
        #expect(IslandPlacement.form(of: island.screen, state: island.state) == .notchAlone)
        #expect(opened.changes == 3)
        island.studioChanged()
        #expect(opened.changes == 3)
        #expect(!island.state.isOpen && opened.places.isEmpty)
    }

    // MARK: - Where it sits, and its shape (CC-78)

    /// A 14-inch MacBook Pro's built-in display at its default size: a notch 188 points wide
    /// and 32 tall, the Dock at the bottom.
    let notched = IslandFixtures.notched
    /// A display with no notch: the menu bar 25 points tall, the Dock hidden.
    let flat = IslandFixtures.flat
    /// The tokens' sizes, written out: the band 32 points tall without a notch, wings of its
    /// height and 8, the open Island 400 wide, its corners 6 and 10 closed, 14 and 18 open.
    let metrics = IslandMetrics(
        band: 32, wingPadding: 8, openedWidth: 400, boardRow: 32, statusRow: 24, latestRow: 32, questionRow: 48, emptyRow: 40,
        gap: 8, closedTopRadius: 6, closedBottomRadius: 10, openedTopRadius: 14, openedBottomRadius: 18)

    func geometry(_ form: IslandGeometry.Form, rows: CGFloat = 0, on display: IslandDisplay) -> IslandGeometry {
        IslandPlacement.geometry(form, rows: rows, on: display, metrics: metrics)
    }

    @Test func withANotchTheClosedIslandIsTheNotchAloneWhileNothingWaitsAndTakesNoClick() throws {
        let notch = try #require(IslandPlacement.notch(on: notched))
        #expect(notch == CGRect(x: 662, y: 950, width: 188, height: 32))
        // Joined to the notch: its top on the screen's top edge.
        #expect(IslandPlacement.top(on: notched) == 982)
        let alone = geometry(.notchAlone, on: notched)
        #expect(alone.body == notch)
        #expect(!alone.isShown)
        // As the presenter has it: nothing waits, nothing is read yet, no board is paired.
        for name in ["no-board-paired", "loading"] {
            let island = screen(try studio(name))
            #expect(IslandPlacement.form(of: island, state: IslandState()) == .notchAlone, "\(name)")
        }
        let quiet = try #require(IslandFixtures.state(named: "collapsed-nothing-waiting"))
        #expect(IslandPlacement.form(of: IslandFixtures.screen(quiet), state: IslandState()) == .notchAlone)
        // The shortcut opens it all the same.
        #expect(IslandPlacement.form(of: IslandFixtures.screen(quiet), state: IslandState(isOpen: true, openedBy: .keyboard)) == .open)
    }

    @Test func withANotchTheGlanceIsTheNotchWithAWingEitherSideInsideTheMenuBarsHeight() throws {
        let notch = try #require(IslandPlacement.notch(on: notched))
        let glance = geometry(.glance, on: notched)
        #expect(glance.isShown)
        // The notch grown a little: as tall as the notch, inside the menu bar's height, its top
        // on the screen's top edge, a wing of the notch's height and 8 points either side.
        #expect(glance.body == CGRect(x: 622, y: 950, width: 268, height: 32))
        #expect(glance.band == 32 && glance.wing == 40)
        #expect(glance.leftWing == CGRect(x: 622, y: 950, width: 40, height: 32))
        #expect(glance.rightWing == CGRect(x: 850, y: 950, width: 40, height: 32))
        #expect(glance.leftWing.maxX == notch.minX && glance.rightWing.minX == notch.maxX)
        // Its top corners turn out 6 points into the menu bar, and its bottom ones round by 10.
        #expect(glance.topRadius == 6 && glance.bottomRadius == 10)
        #expect(glance.frame == CGRect(x: 616, y: 950, width: 280, height: 32))
        #expect(glance.frame.maxY == notched.frame.maxY && glance.frame.minY == notched.visibleFrame.maxY)
        // As the presenter has it: something waits.
        let island = screen(try studio("counts"))
        #expect(IslandPlacement.form(of: island, state: IslandState()) == .glance)
        #expect(IslandPlacement.geometry(of: island, state: IslandState(), on: notched, metrics: metrics) == glance)
    }

    @Test func eachWingIsNoWiderThanTheNotchIsTallAndItsPadding() throws {
        // Whatever the notch's size and the padding, a wing beside it is its height and the
        // padding wide, no more, so that it hides no item of the menu bar beside the notch.
        for height in [24, 32, 38, 44] as [CGFloat] {
            for width in [160, 188, 200, 240] as [CGFloat] {
                for padding in [0, 4, 8, 12] as [CGFloat] {
                    var display = notched
                    display.safeTop = height
                    let side = (display.frame.width - width) / 2
                    display.notchSides = (left: side, right: side)
                    var metrics = self.metrics
                    metrics.wingPadding = padding
                    let notch = try #require(IslandPlacement.notch(on: display))
                    let glance = IslandPlacement.geometry(.glance, rows: 0, on: display, metrics: metrics)
                    let label = "\(width)x\(height), padding \(padding)"
                    #expect(glance.wing == height + padding, "\(label)")
                    #expect(glance.leftWing.width <= notch.height + padding, "\(label)")
                    #expect(glance.rightWing.width <= notch.height + padding, "\(label)")
                    #expect(glance.body.width == notch.width + 2 * glance.wing, "\(label)")
                    #expect(glance.body.height == notch.height, "\(label)")
                    #expect(glance.leftWing.maxX == notch.minX && glance.rightWing.minX == notch.maxX, "\(label)")
                    // Nothing but the curve at its top corners reaches further.
                    #expect(glance.frame.minX == notch.minX - height - padding - metrics.closedTopRadius, "\(label)")
                }
            }
        }
    }

    @Test func theOpenIslandGrowsDownAndWiderFromTheNotchItsCornersWithIt() throws {
        let notch = try #require(IslandPlacement.notch(on: notched))
        let island = screen(try studio("counts"))
        let opened = IslandState(isOpen: true, openedBy: .hover)
        let rows = IslandPlacement.rowsHeight(of: island, metrics: metrics)
        // The room above, pow/cc-app's row and its task In Review, the room between the boards,
        // pow/commitcycle's row, its hand-in and its request, and the room below. Each sum is an
        // integer of its own before #expect compares it as a CGFloat: Xcode's type checker gave up
        // on eight literals added up as one side of an #expect (CC-80), and Linux compares an
        // integer and a CGFloat as different types.
        let gap = 8
        let row = 32
        let height = gap + row + row + gap + row + row + row + gap
        #expect(rows == CGFloat(height))
        let open = IslandPlacement.geometry(of: island, state: opened, on: notched, metrics: metrics)
        #expect(open.form == .open)
        // Centred on the notch, its top on the screen's top edge, the band the notch's height.
        #expect(open.body == CGRect(x: 556, y: 982 - 32 - rows, width: 400, height: 32 + rows))
        #expect(open.body.midX == notch.midX && open.body.maxY == notched.frame.maxY)
        #expect(open.band == notch.height)
        // Wider and taller than the glance, its corners grown.
        let glance = geometry(.glance, on: notched)
        #expect(open.body.width > glance.body.width && open.body.height > glance.body.height)
        #expect(open.topRadius == 14 && open.bottomRadius == 18)
        #expect(open.topRadius > glance.topRadius && open.bottomRadius > glance.bottomRadius)
        // Never narrower than the glance: beside a notch as wide as the open Island, it is the
        // notch and its wings.
        var wide = notched
        wide.notchSides = (left: 576, right: 576)
        let wideNotch = try #require(IslandPlacement.notch(on: wide))
        #expect(wideNotch.width == 360)
        // The notch, and a wing each side as tall as it and the padding wide.
        let notchAndWings: Int = 360 + 2 * (32 + 8)
        #expect(IslandPlacement.geometry(.open, rows: rows, on: wide, metrics: metrics).body.width == CGFloat(notchAndWings))
        // No board paired: the line that says so, with the room above and below it.
        let empty = screen(try studio("no-board-paired"))
        let emptyLine = gap + 40 + gap
        #expect(IslandPlacement.rowsHeight(of: empty, metrics: metrics) == CGFloat(emptyLine))
    }

    @Test func withoutANotchTheSameShapeHangsUnderTheMenuBarAsWideAsWhatItShows() throws {
        #expect(IslandPlacement.notch(on: flat) == nil)
        // Its top on the menu bar's bottom edge.
        #expect(IslandPlacement.top(on: flat) == 1055)
        // Nothing waits: no width at all, nothing drawn.
        let alone = geometry(.notchAlone, on: flat)
        #expect(alone.body == CGRect(x: 960, y: 1023, width: 0, height: 32) && !alone.isShown)
        // Something waits: the mark's wing and the count's, side by side, at the top centre.
        let glance = geometry(.glance, on: flat)
        #expect(glance.body == CGRect(x: 920, y: 1023, width: 80, height: 32))
        #expect(glance.leftWing == CGRect(x: 920, y: 1023, width: 40, height: 32))
        #expect(glance.rightWing == CGRect(x: 960, y: 1023, width: 40, height: 32))
        #expect(glance.frame.maxY == flat.visibleFrame.maxY)
        // Open: wider and taller, the same top.
        let open = geometry(.open, rows: 100, on: flat)
        #expect(open.body == CGRect(x: 760, y: 923, width: 400, height: 132))
        #expect(open.topRadius == 14 && open.bottomRadius == 18)
        // The menu bar hides itself: windows may use the whole screen, and the Island still
        // hangs where the menu bar's bottom edge is when it comes down.
        var hidden = flat
        hidden.visibleFrame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        #expect(IslandPlacement.top(on: hidden) == 1056)
        #expect(IslandPlacement.geometry(.glance, rows: 0, on: hidden, metrics: metrics).body.maxY == 1056)
        // A screen whose notch the system reports with no menu bar beside it has none.
        var odd = notched
        odd.notchSides = (left: 0, right: 1512)
        #expect(IslandPlacement.notch(on: odd) == nil)
        #expect(IslandPlacement.top(on: odd) == 950)
        odd.notchSides = (left: 662, right: 662)
        odd.safeTop = 0
        #expect(IslandPlacement.notch(on: odd) == nil)
    }

    @Test func theCanvasHoldsEveryShapeTheIslandTakesAndTheMenuBarIsAboveIt() throws {
        #expect(IslandPlacement.menuBar(on: notched) == CGRect(x: 0, y: 950, width: 1512, height: 32))
        #expect(IslandPlacement.menuBar(on: flat) == CGRect(x: 0, y: 1055, width: 1920, height: 25))
        for display in [notched, flat] {
            let canvas = IslandPlacement.canvas(on: display, metrics: metrics)
            // Its top is the Island's, and it stays on the screen.
            #expect(canvas.maxY == IslandPlacement.top(on: display))
            #expect(display.frame.contains(canvas))
            for rows in [0, 56, 184, 400, 5_000] as [CGFloat] {
                for form in [IslandGeometry.Form.notchAlone, .glance, .open] {
                    let shape = IslandPlacement.geometry(form, rows: rows, on: display, metrics: metrics)
                    #expect(canvas.contains(shape.frame), "\(form), \(rows)")
                }
            }
            // While it moves, the panel holds where it was and where it goes, with room beside
            // and under them for the spring's overshoot, and none above.
            let glance = IslandPlacement.geometry(.glance, rows: 0, on: display, metrics: metrics)
            let open = IslandPlacement.geometry(.open, rows: 184, on: display, metrics: metrics)
            for (from, to) in [(glance.frame, open), (open.frame, glance)] {
                let moving = IslandPlacement.motionFrame(from: from, to: to, canvas: canvas)
                #expect(moving.contains(glance.frame) && moving.contains(open.frame))
                #expect(moving.maxY == open.frame.maxY)
                #expect(moving.minY == open.frame.minY - IslandPlacement.motionRoom)
                #expect(moving.minX == open.frame.minX - IslandPlacement.motionRoom)
                #expect(moving.maxX == open.frame.maxX + IslandPlacement.motionRoom)
                #expect(canvas.contains(moving))
            }
            // What SwiftUI draws there: from the canvas's top left corner, y growing down.
            let local = IslandPlacement.local(glance.body, in: canvas)
            #expect(local.minX == glance.body.minX - canvas.minX && local.minY == 0)
            #expect(local.size == glance.body.size)
        }
        let canvas = IslandPlacement.canvas(on: notched, metrics: metrics)
        #expect(canvas == CGRect(x: 538, y: 66, width: 436, height: 916))
        #expect(IslandPlacement.local(CGRect(x: 622, y: 950, width: 268, height: 32), in: canvas) == CGRect(x: 84, y: 0, width: 268, height: 32))
        // The spring's overshoot, for a change as tall as the room under the notch, stays inside
        // the room the panel keeps.
        let lowest = (0...1_000).map { IslandMotion.remaining(after: Double($0) / 1_000) }.min() ?? 0
        #expect(-lowest * Double(IslandPlacement.maxHeight(on: notched)) < Double(IslandPlacement.motionRoom))
    }

    @Test func itNeverRunsPastTheDockOrTheScreensEdges() {
        // Taller than the room under its top: it stops at the Dock, and its boards scroll.
        #expect(IslandPlacement.maxHeight(on: notched) == 912)
        let tall = geometry(.open, rows: 5_000, on: notched)
        #expect(tall.body.minY == notched.visibleFrame.minY && tall.body.maxY == 982)
        // Wider than the screen: the screen's width, the curve at its top corners inside it.
        var metrics = self.metrics
        metrics.openedWidth = 3_000
        let wide = IslandPlacement.geometry(.open, rows: 100, on: flat, metrics: metrics)
        #expect(wide.frame.minX == 0 && wide.frame.maxX == 1920)
        // A screen to the left of the one with the menu bar moves nothing: the frame is the
        // menu bar's screen's own.
        var moved = flat
        moved.frame.origin.x = 1440
        moved.visibleFrame.origin.x = 1440
        let middle: CGFloat = 2400
        #expect(geometry(.glance, on: moved).body.midX == middle)
        #expect(geometry(.open, rows: 100, on: moved).body.midX == middle)
    }

    // MARK: - How it moves (CC-78)

    @Test func aChangeOfFormSpringsCrossFadesUnderReduceMotionAndIsAtOnceForAKey() {
        let alone = geometry(.notchAlone, on: notched)
        let glance = geometry(.glance, on: notched)
        let open = geometry(.open, rows: 100, on: notched)
        // The pointer resting on it, a click, or the app's own change of what waits.
        #expect(IslandMotion.between(glance, open, keyboard: false, reduceMotion: false) == .spring)
        #expect(IslandMotion.between(open, glance, keyboard: false, reduceMotion: false) == .spring)
        #expect(IslandMotion.between(alone, glance, keyboard: false, reduceMotion: false) == .spring)
        #expect(IslandMotion.between(glance, alone, keyboard: false, reduceMotion: false) == .spring)
        // Reduce Motion: a cross-fade.
        #expect(IslandMotion.between(glance, open, keyboard: false, reduceMotion: true) == .fade)
        #expect(IslandMotion.between(open, alone, keyboard: false, reduceMotion: true) == .fade)
        // The shortcut, Escape, Return: at once, as every key's change in the app.
        #expect(IslandMotion.between(glance, open, keyboard: true, reduceMotion: false) == .atOnce)
        #expect(IslandMotion.between(open, glance, keyboard: true, reduceMotion: true) == .atOnce)
        // The first shape, and a change within one form, as rows come and go: at once.
        let taller = geometry(.open, rows: 200, on: notched)
        #expect(IslandMotion.between(nil, glance, keyboard: false, reduceMotion: false) == .atOnce)
        #expect(IslandMotion.between(open, taller, keyboard: false, reduceMotion: false) == .atOnce)
        #expect(IslandMotion.between(glance, glance, keyboard: false, reduceMotion: false) == .atOnce)
        // But while the spring is under way, a change within one form joins it, so that a board
        // read as the Island opens does not stop it short; not a cross-fade's, nor a key's.
        #expect(IslandMotion.between(open, taller, keyboard: false, reduceMotion: false, moving: .spring) == .spring)
        #expect(IslandMotion.between(open, taller, keyboard: false, reduceMotion: false, moving: .fade) == .atOnce)
        #expect(IslandMotion.between(open, taller, keyboard: false, reduceMotion: true, moving: .spring) == .atOnce)
        #expect(IslandMotion.between(open, taller, keyboard: true, reduceMotion: false, moving: .spring) == .atOnce)
        #expect(IslandMotion.between(nil, taller, keyboard: false, reduceMotion: false, moving: .spring) == .atOnce)
        #expect(IslandMotion.between(open, glance, keyboard: false, reduceMotion: false, moving: .fade) == .spring)
    }

    @Test func theSpringTakesAboutFourTenthsOfASecondCloseToCriticallyDampedAndIsAtRestBySettle() {
        #expect(IslandMotion.response == 0.4)
        #expect(IslandMotion.dampingFraction >= 0.85 && IslandMotion.dampingFraction <= 1)
        #expect(IslandMotion.remaining(after: 0) == 1)
        // Half the way in a tenth of a second, most of it in two, all but a hair in four.
        #expect(abs(IslandMotion.remaining(after: 0.1) - 0.5) < 0.05)
        #expect(IslandMotion.remaining(after: 0.2) < 0.15)
        #expect(abs(IslandMotion.remaining(after: 0.4)) < 0.002)
        // Its overshoot, past where it goes, is under a fifth of a percent: no bounce one sees,
        // as the design system's motion allows.
        var lowest = 1.0
        for step in 0...1_000 {
            let time = Double(step) / 1_000
            let left = IslandMotion.remaining(after: time)
            lowest = min(lowest, left)
            #expect(abs(left) <= IslandMotion.envelope(after: time) + 1e-12, "\(time)")
        }
        #expect(lowest < 0 && lowest > -0.002)
        // By `settle`, a change as tall as any screen has under a point to go, from then on.
        #expect(IslandMotion.envelope(after: IslandMotion.settle) * 1_000 < 1)
        #expect(IslandMotion.envelope(after: IslandMotion.settle + 1) < IslandMotion.envelope(after: IslandMotion.settle))
        #expect(IslandMotion.settle > IslandMotion.response && IslandMotion.settle < 1)
    }

    // MARK: - The setting

    @Test func showTheIslandIsOnUntilTurnedOffAndKeptUnderOneKeyOnlyWhileOff() throws {
        let suite = "cc-island-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = IslandSettingsStore(defaults: defaults)
        #expect(store.isShown)
        #expect(defaults.object(forKey: AppDefaults.showIsland) == nil)
        store.isShown = false
        #expect(defaults.object(forKey: AppDefaults.showIsland) != nil)
        // Kept across launches: a new store reads it.
        #expect(!IslandSettingsStore(defaults: defaults).isShown)
        let keys = Set((defaults.persistentDomain(forName: suite) ?? [:]).keys)
        #expect(keys == [AppDefaults.showIsland])
        #expect(keys.isSubset(of: AppDefaults.owned))
        store.isShown = true
        #expect(defaults.object(forKey: AppDefaults.showIsland) == nil)
        #expect(IslandSettingsStore(defaults: defaults).isShown)
        // The tests' store writes nothing.
        let held = IslandSettingsStore(holding: false)
        #expect(!held.isShown)
        held.isShown = true
        #expect(held.isShown)
    }

    @Test func theMenuOpensTheIslandAndCarriesItsSetting() {
        let menu = MenuPresenter.screen(StudioState(core: .running(version: "0.1.0")), keyed: [], context: context)
        #expect(menu.openIsland == MenuRow(text: "Open the Island", voiceOver: "Open the Island", action: .openIsland))
        #expect(menu.showIsland == "Show the Island")
    }
}
