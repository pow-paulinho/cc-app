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
/// pointer and keys do; where it sits on a screen with a notch and on one without; and its
/// setting, kept in the app's defaults.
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
        var big = StudioFixtures.commitcycleView()
        big.counts = BoardView.Counts(triage: 0, todo: 0, inProgress: 2_300, inReview: 1_468, done: 0, canceled: 0)
        let thousands = screen(StudioFixtures.read([big], showing: commitcycle))
        #expect(try board(thousands, commitcycle).header.detail == "1,470 waiting · 2,300 working")
        #expect(thousands.collapsed.count == "1,470 waiting")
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
        #expect(island.collapsed.count == nil)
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
        #expect(island.collapsed.count == nil)
        #expect(island.collapsed.voiceOver == "CC, not read yet")
    }

    @Test func withNothingWaitingTheCollapsedIslandShowsTheMarkAloneAndEachBoardItsCounts() throws {
        let fixture = try #require(IslandFixtures.state(named: "opened-nothing-waiting"))
        let island = IslandFixtures.screen(fixture)
        #expect(island.collapsed.count == nil)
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
        // Closed: nothing to draw.
        island.studioChanged()
        #expect(opened.changes == 0)
        island.open(.keyboard)
        island.move(.down)
        #expect(island.state.selected?.id == "CC-5")
        island.studioChanged()
        #expect(opened.changes == 3)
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

    // MARK: - Where it sits

    /// A 14-inch MacBook Pro's built-in display at its default size: a notch 188 points wide
    /// and 32 tall, the Dock at the bottom.
    let notched = IslandDisplay(
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: CGRect(x: 0, y: 70, width: 1512, height: 880),
        notchSides: (left: 662, right: 662), safeTop: 32, menuBarHeight: 24)
    /// A display with no notch: the menu bar 25 points tall over the Dock.
    let flat = IslandDisplay(
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1055),
        menuBarHeight: 24)

    @Test func withANotchItHangsFromTheNotchCentredOnItAndAtLeastAsWide() throws {
        let notch = try #require(IslandPlacement.notch(on: notched))
        #expect(notch == CGRect(x: 662, y: 950, width: 188, height: 32))
        #expect(IslandPlacement.top(on: notched) == 950)
        // Collapsed narrower than the notch, it is as wide as the notch, under it.
        let collapsed = IslandPlacement.frame(CGSize(width: 168, height: 32), on: notched)
        #expect(collapsed == CGRect(x: 662, y: 918, width: 188, height: 32))
        // Opened, centred on the notch, its top on the menu bar's bottom edge: over no menu.
        let opened = IslandPlacement.frame(CGSize(width: 400, height: 300), on: notched)
        #expect(opened == CGRect(x: 556, y: 650, width: 400, height: 300))
        #expect(opened.maxY <= notched.frame.maxY - notched.safeTop)
    }

    @Test func withoutANotchItHangsAtTheTopCentreUnderTheMenuBar() {
        #expect(IslandPlacement.notch(on: flat) == nil)
        #expect(IslandPlacement.top(on: flat) == 1055)
        let collapsed = IslandPlacement.frame(CGSize(width: 168, height: 32), on: flat)
        #expect(collapsed == CGRect(x: 876, y: 1023, width: 168, height: 32))
        // The menu bar hides itself: windows may use the whole screen, and the Island still
        // hangs where the menu bar's bottom edge is when it comes down.
        var hidden = flat
        hidden.visibleFrame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        #expect(IslandPlacement.top(on: hidden) == 1056)
        // A screen whose notch the system reports with no menu bar beside it has none.
        var odd = notched
        odd.notchSides = (left: 0, right: 1512)
        #expect(IslandPlacement.notch(on: odd) == nil)
        odd.notchSides = (left: 662, right: 662)
        odd.safeTop = 0
        #expect(IslandPlacement.notch(on: odd) == nil)
    }

    @Test func itNeverRunsPastTheDockOrTheScreensEdges() {
        // Taller than the room under the menu bar: it stops at the Dock, and its boards scroll.
        #expect(IslandPlacement.maxHeight(on: notched) == 880)
        let tall = IslandPlacement.frame(CGSize(width: 400, height: 5_000), on: notched)
        #expect(tall.minY == notched.visibleFrame.minY && tall.maxY == 950)
        // Wider than the screen, it is the screen's width.
        let wide = IslandPlacement.frame(CGSize(width: 3_000, height: 32), on: flat)
        #expect(wide.minX == 0 && wide.width == 1920)
        // A screen to the left of the one with the menu bar moves nothing: the frame is the
        // menu bar's screen's own.
        var moved = flat
        moved.frame.origin.x = 1440
        moved.visibleFrame.origin.x = 1440
        let middle: CGFloat = 2400
        #expect(IslandPlacement.frame(CGSize(width: 168, height: 32), on: moved).midX == middle)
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
