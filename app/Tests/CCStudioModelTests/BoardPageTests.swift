import CCBoardView
import CCFixtures
import Foundation
import Testing

@testable import CCStudioModel

/// The Board page (CC-31): its columns and counts, each of the console's filters as its
/// controls set them and as the page shows them, its stat chips, an empty column, a board
/// with no tasks, what VoiceOver reads, the page each row opens, and its ways in from the
/// room and the menu. The lists are the fixtures', which apply the filters as the core does;
/// the core's own tests pin how it applies them.
@Suite @MainActor struct BoardPageTests {
    let board = BoardPageFixtures.board
    let context = StudioFixtures.model(StudioState()).context

    /// The Board page of a state, as the window shows it.
    func page(_ state: StudioState) throws -> PageScreen {
        let page = try #require(StudioPresenter.screen(state, appearance: .system, context: context).page)
        #expect(page.place == .board(board))
        return page
    }

    /// A fixture state, by name.
    func page(_ name: String) throws -> PageScreen {
        try page(BoardPageFixtures.state(name))
    }

    /// The state with the filters chosen and the core's answer for them.
    func filtered(_ filters: BoardList.Filters) -> StudioState {
        var state = BoardPageFixtures.state("content")
        state.filter(board, filters)
        state.receive(BoardPageFixtures.list(BoardPageFixtures.tasks(), filters: filters.normalized))
        return state
    }

    /// Each column's row ids, by its title.
    func ids(_ page: PageScreen) -> [String: [String]] {
        Dictionary(
            uniqueKeysWithValues: page.sections.map { section in
                (section.title, section.blocks.flatMap { block -> [String] in
                    if case .rows(let rows) = block { return rows.map(\.id) }
                    return []
                })
            })
    }

    func rows(_ page: PageScreen) -> [PageRow] {
        page.sections.flatMap { section in
            section.blocks.flatMap { block -> [PageRow] in
                if case .rows(let rows) = block { return rows }
                return []
            }
        }
    }

    // MARK: - The columns

    @Test func theColumnsAreEveryStateWithItsCountAndItsRowsAndEachRowOpensItsTask() throws {
        let page = try page("content")
        #expect(page.eyebrow == "pow/commitcycle")
        #expect(page.title == "Board")
        #expect(page.voiceOver == "pow/commitcycle. Board")
        #expect(page.back.voiceOver == "Back to pow/commitcycle")
        #expect(page.lastRead == "Updated 12\u{00A0}s ago")
        #expect(page.notice == nil && page.loading == nil && page.empty == nil)
        #expect(page.sections.map(\.title) == ["Triage", "Todo", "In Progress", "In Review", "Done", "Canceled"])
        #expect(page.sections.map(\.count) == ["3", "5", "3", "2", "4", "1"])
        // Triage the oldest asked for first; Todo by priority, then the oldest first; the rest
        // the most recently updated first.
        #expect(ids(page)["Triage"] == ["CC-1458", "CC-1455", "CC-1452"])
        #expect(ids(page)["Todo"] == ["CC-1444", "CC-1447", "CC-1446", "CC-1450", "CC-1449"])
        #expect(ids(page)["Done"] == ["CC-1417", "CC-1412", "CC-1409", "CC-1401"])
        #expect(ids(page)["In Progress"] == ["CC-1431", "CC-1428", "CC-1440"])
        for row in rows(page) {
            #expect(row.place == .task(board, row.id))
        }
    }

    @Test func aRowSaysWhatTheConsolesCardSaysAndVoiceOverReadsItAllInOne() throws {
        let rows = Dictionary(uniqueKeysWithValues: try rows(page("content")).map { ($0.id, $0) })
        let working = try #require(rows["CC-1431"])
        #expect(working.eyebrow == "CC-1431 · High priority")
        #expect(working.title == "Show a zone's risk in the task drawer")
        #expect(working.lines == ["agent · P-3 #7 · Updated 20\u{00A0}min ago", "Zones: Database schema · Topics: frontend, design", "Grant · 3h 12m left"])
        #expect(working.chip == nil)
        #expect(
            working.voiceOver
                == "CC-1431, Show a zone's risk in the task drawer, In Progress, High priority, agent, plan P-3 #7, zones Database schema, topics frontend, design, Grant · 3h 12m left, Updated 20\u{00A0}min ago")
        // Stuck: why, in a line, and a chip that says so.
        let spec = try #require(rows["CC-1446"])
        #expect(spec.lines.last == "Stuck · missing its non-goals and acceptance criteria")
        #expect(spec.chip == Chip(text: "Stuck", tone: .warning))
        #expect(rows["CC-1447"]?.lines.last == "Stuck · waits on the owner of Database schema to approve access")
        #expect(rows["CC-1450"]?.lines.last == "Stuck · declares legacy, which the zone map does not hold")
        #expect(rows["CC-1440"]?.lines.suffix(2) == ["No grant", "Stuck · no grant behind it"])
        #expect(rows["CC-1428"]?.lines.last == "Grant expired")
        // Nobody named: unassigned, as the console says it.
        #expect(rows["CC-1455"]?.lines.first == "unassigned · Updated 3\u{00A0}h ago")
    }

    @Test func anEmptyColumnSaysWhyAsTheConsolesDoes() throws {
        // Filters off: what has to happen for a card to arrive.
        var state = BoardPageFixtures.state("content")
        state.receive(BoardPageFixtures.list(BoardPageFixtures.tasks().filter { $0.state != .inReview }, filters: .unfiltered))
        let review = try #require(try page(state).sections.first { $0.title == "In Review" })
        #expect(review.count == "0")
        #expect(review.blocks == [.empty("Nothing in In Review. A task lands here when its branch is handed in.")])
        // Filters on: that nothing matches them.
        let narrowed = try page(filtered(BoardList.Filters(owner: "paulo")))
        let working = try #require(narrowed.sections.first { $0.title == "In Progress" })
        #expect(working.blocks == [.empty("No matches here. Nothing in this column matches the current filters.")])
        #expect(try page("no-matches").sections.allSatisfy { $0.blocks == [.empty("No matches here. Nothing in this column matches the current filters.")] })
    }

    @Test func aBoardWithNoTasksSaysSoWithNoColumnsAndNoFilters() throws {
        let page = try page("no-tasks")
        #expect(page.empty == PageEmpty(title: "No tasks on pow/commitcycle yet", text: "A card lands in Triage the moment somebody files a request."))
        #expect(page.sections.isEmpty)
        #expect(page.board == nil)
        #expect(page.loading == nil)
    }

    @Test func aColumnLongerThanAPageShowsItsFirstWithNextAndNothingSaysToNarrowTheFilters() throws {
        // CC-72: a page of 30 at a time, Next to the rest; ListPagesTests turns it.
        let page = try page("long")
        let done = try #require(page.sections.first { $0.title == "Done" })
        #expect(done.count == "75")
        #expect(
            done.blocks.last
                == .listPager(
                    ListPager(label: "1–30 of 75", voiceOver: "Done, tasks 1 to 30 of 75", previous: nil, next: .column(board, .done, page: 1))))
        let mores = page.sections.flatMap(\.blocks).filter { block in
            if case .more = block { return true }
            return false
        }
        #expect(mores.isEmpty)
        let row = try #require(rows(page).first { $0.id == "CC-14000" })
        #expect(row.lines[1].hasSuffix("+2 · Topics: frontend, backend +2"))
    }

    @Test func untilTheListsAreReadThePageSaysItIsReadingAndNoneOfWhatItHolds() throws {
        let page = try page("loading")
        #expect(page.loading == RoomLoading(text: "Reading the tasks of pow/commitcycle…", isBusy: true))
        #expect(page.sections.isEmpty && page.board == nil && page.empty == nil)
        #expect(page.lastRead == "Updating…")
        var stopped = BoardPageFixtures.state("loading")
        stopped.coreChanged(.stopped)
        #expect(try self.page(stopped).loading == RoomLoading(text: "Nothing has been read from pow/commitcycle yet.", isBusy: false))
    }

    @Test func aBoardThatCannotBeReachedKeepsItsLastListsUnderTheRoomsLineAndOneNotPairedShowsNone() throws {
        let unreachable = try page("unreachable")
        #expect(unreachable.notice?.button?.label == "Retry")
        #expect(unreachable.notice?.text.hasPrefix("Could not reach dash.commitcycle.com") == true)
        #expect(unreachable.sections.count == 6)
        #expect(unreachable.lastRead == "Updated 4\u{00A0}min ago")
        let notPaired = try page("not-paired")
        #expect(notPaired.notice?.button?.label == "Pair again")
        #expect(notPaired.sections.isEmpty && notPaired.board == nil && notPaired.loading == nil)
        #expect(notPaired.lastRead == nil)
    }

    // MARK: - The filters

    @Test func theFilterBarOffersTheConsolesChoicesFromTheBoardsTasks() throws {
        let bar = try #require(try page("content").board)
        #expect(bar.search == BoardSearch(label: "Search tasks by ID or title", placeholder: "Search by ID or title", query: ""))
        #expect(bar.pickers.map(\.kind) == [.zone, .owner, .plan, .topic])
        #expect(bar.pickers.map(\.label) == ["Filter by zone", "Filter by owner", "Filter by plan", "Filter by topic"])
        #expect(bar.pickers.map(\.value) == ["All zones", "Anyone", "All plans", "All topics"])
        #expect(bar.pickers.allSatisfy { !$0.isActive && $0.more == nil })
        #expect(
            bar.pickers[0].choices.map(\.text)
                == ["All zones", "No zone declared", "Shared contracts", "Enforcement layers", "legacy", "Database schema"])
        #expect(bar.pickers[1].choices.map(\.text) == ["Anyone", "agent", "paulo", "unassigned"])
        #expect(bar.pickers[2].choices.map(\.text) == ["All plans", "P-1 · The board's first release", "P-3 · Zones a person can read at a glance"])
        #expect(bar.pickers[3].choices.map(\.text) == ["All topics", "backend", "design", "frontend"])
        #expect(bar.stuck == BoardToggle(text: "Stuck", voiceOver: "Stuck tasks only", isOn: false, filters: BoardList.Filters(stuck: true)))
        #expect(bar.active == nil && bar.clear == nil && bar.shown == nil)
        #expect(bar.summary == "18 tasks")
        #expect(!bar.isUpdating)
    }

    @Test func textNarrowsByIdAndTitleAsTypedAndTheFieldKeepsWhatWasTyped() throws {
        let bar = try #require(try page("content").board)
        let filters = bar.searching("zone")
        #expect(filters == BoardList.Filters(query: "zone"))
        #expect(bar.searching("") == .unfiltered)
        let page = try page(filtered(filters))
        let narrowed = try #require(page.board)
        #expect(narrowed.search.query == "zone")
        #expect(narrowed.active == "1 filter")
        #expect(narrowed.shown == "5 of 18 shown")
        #expect(narrowed.summary == "5 of 18 tasks shown")
        #expect(narrowed.clear == BoardFilterButton(text: "Clear", voiceOver: "Clear the filters", filters: .unfiltered))
        #expect(rows(page).map(\.id) == ["CC-1458", "CC-1444", "CC-1450", "CC-1431", "CC-1409"])
    }

    @Test func eachPickerSetsItsFilterAndShowsItsChoice() throws {
        let bar = try #require(try page("content").board)
        func choice(_ kind: BoardPicker.Kind, _ text: String) throws -> BoardChoice {
            let picker = try #require(bar.pickers.first { $0.kind == kind })
            return try #require(picker.choices.first { $0.text == text })
        }
        let cases: [(BoardPicker.Kind, String, BoardList.Filters, [String])] = [
            (.zone, "Database schema", BoardList.Filters(zone: "schema"), ["CC-1444", "CC-1447", "CC-1431"]),
            (.zone, "No zone declared", BoardList.Filters(noZone: true), ["CC-1458", "CC-1455", "CC-1452", "CC-1446", "CC-1449", "CC-1440", "CC-1425", "CC-1419", "CC-1417", "CC-1412", "CC-1401", "CC-1398"]),
            (.owner, "paulo", BoardList.Filters(owner: "paulo"), ["CC-1458", "CC-1452", "CC-1449", "CC-1425", "CC-1401", "CC-1398"]),
            (.plan, "P-3 · Zones a person can read at a glance", BoardList.Filters(plan: "P-3"), ["CC-1444", "CC-1446", "CC-1431", "CC-1428", "CC-1417"]),
            (.topic, "design", BoardList.Filters(topic: "design"), ["CC-1452", "CC-1431", "CC-1398"]),
        ]
        for (kind, text, filters, expected) in cases {
            let picked = try choice(kind, text)
            #expect(picked.filters == filters, "\(kind) \(text)")
            let page = try page(filtered(picked.filters))
            #expect(rows(page).map(\.id) == expected, "\(kind) \(text)")
            let shown = try #require(page.board)
            let picker = try #require(shown.pickers.first { $0.kind == kind })
            #expect(picker.value == text && picker.isActive, "\(kind) \(text)")
            #expect(picker.choices.filter(\.isSelected).map(\.text) == [text], "\(kind) \(text)")
            #expect(shown.active == "1 filter", "\(kind) \(text)")
            // Its first choice lets go of it.
            #expect(picker.choices[0].filters == .unfiltered, "\(kind) \(text)")
        }
        // A zone in place of no zone, and no zone in place of a zone.
        let none = try #require(try page(filtered(BoardList.Filters(noZone: true))).board)
        #expect(none.pickers[0].choices.first { $0.text == "Database schema" }?.filters == BoardList.Filters(zone: "schema"))
    }

    @Test func stuckNarrowsToTheStuckTasksAndPressedAgainLetsGo() throws {
        let page = try page("stuck")
        let bar = try #require(page.board)
        #expect(bar.stuck.isOn)
        #expect(bar.stuck.filters == .unfiltered)
        #expect(rows(page).map(\.id) == ["CC-1447", "CC-1446", "CC-1450", "CC-1440"])
        #expect(rows(page).allSatisfy { $0.chip?.text == "Stuck" })
        #expect(bar.active == "1 filter")
    }

    @Test func theStatChipsCountTheWholeBoardAndEachNarrowsToItsState() throws {
        let content = try #require(try page("content").board)
        #expect(content.statsLabel == "Filter by count")
        // CC-72: the console's chip of the tasks in review whose pull requests all merged, after
        // in review; ListPagesTests counts it.
        #expect(content.stats.map(\.label) == ["open", "in review", "in review with PR merged", "in progress", "to do", "triage"])
        #expect(content.stats.map(\.value) == ["13", "2", "0", "3", "5", "3"])
        #expect(
            content.stats.map(\.voiceOver) == ["13 open", "2 in review", "0 in review with PR merged", "3 in progress", "5 to do", "3 triage"])
        // Open is chosen while nothing narrows the lists.
        #expect(content.stats.map(\.isOn) == [true, false, false, false, false, false])
        #expect(content.stats[3].filters == BoardList.Filters(state: .inProgress))

        let page = try page("stat-chip")
        let chip = try #require(page.board)
        #expect(chip.stats.map(\.isOn) == [false, false, false, true, false, false])
        // The counts are the whole board's, whatever the filters.
        #expect(chip.stats.map(\.value) == content.stats.map(\.value))
        #expect(chip.stats[3].filters == .unfiltered)
        #expect(chip.stats[0].filters == .unfiltered)
        #expect(chip.stats[1].filters == BoardList.Filters(state: .inReview))
        #expect(ids(page)["In Progress"] == ["CC-1431", "CC-1428", "CC-1440"])
        #expect(ids(page)["Todo"] == [])
        #expect(chip.shown == "3 of 18 shown")
    }

    @Test func filtersTogetherNarrowTogetherAndClearLetsGoOfThemAll() throws {
        let page = try page("filtered")
        let bar = try #require(page.board)
        #expect(bar.active == "2 filters")
        #expect(bar.shown == "4 of 18 shown")
        #expect(rows(page).map(\.id) == ["CC-1444", "CC-1450", "CC-1431", "CC-1409"])
        #expect(bar.pickers[1].value == "agent")
        // Every control keeps the others' filters.
        #expect(bar.stuck.filters == BoardList.Filters(query: "zone", owner: "agent", stuck: true))
        #expect(bar.stats[1].filters == BoardList.Filters(query: "zone", owner: "agent", state: .inReview))
        #expect(bar.stats.map(\.isOn) == [false, false, false, false, false, false])
        #expect(bar.clear?.filters == .unfiltered)
        // Spaces alone are no filter, as the console counts them.
        #expect(BoardPagePresenter.activeCount(BoardList.Filters(query: "   ")) == 0)
    }

    @Test func untilTheCoreAnswersForTheFiltersChosenThePageShowsTheLastListsAsBeingReadAgain() throws {
        var state = BoardPageFixtures.state("content")
        state.filter(board, BoardList.Filters(owner: "paulo"))
        let page = try page(state)
        let bar = try #require(page.board)
        #expect(bar.isUpdating)
        #expect(page.lastRead == "Updating…")
        #expect(bar.pickers[1].value == "paulo")
        // The last lists stay shown until the answer comes.
        #expect(rows(page).count == 18)
    }

    // MARK: - The state

    @Test func theBoardPageGoesOnTheStackHoldsItsListsWhileThereAndLetsGoOfThemOnBack() {
        var state = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: board)
        // Lists of a Board page not open are not kept.
        state.receive(BoardList.Snapshot(board: board.description, status: .ok))
        #expect(state.lists.isEmpty)
        #expect(state.listShown == nil)
        state.open(.board(board))
        #expect(state.stack == [.board(board)])
        #expect(state.page == .board(board))
        #expect(state.openPages.isEmpty)
        #expect(state.listShown == BoardList.Address(board: "pow/commitcycle"))
        state.filter(board, BoardList.Filters(query: "", owner: "agent", stuck: false))
        #expect(state.filters(of: board) == BoardList.Filters(owner: "agent"))
        #expect(state.listShown == BoardList.Address(board: "pow/commitcycle", filters: BoardList.Filters(owner: "agent")))
        state.receive(BoardList.Snapshot(board: board.description, status: .ok, filters: BoardList.Filters(owner: "agent")))
        #expect(state.lists[board] != nil)
        // A task's page over it: the lists stay held, and the reader asks for none.
        state.open(.task(board, "CC-1431"))
        #expect(state.listShown == nil)
        #expect(state.lists[board] != nil)
        #expect(state.openPages == [PageAddress(board: "pow/commitcycle", place: .task("CC-1431"))])
        state.back()
        #expect(state.listShown == BoardList.Address(board: "pow/commitcycle", filters: BoardList.Filters(owner: "agent")))
        // Back to the room: the lists go, and the filters chosen stay for the next visit.
        state.back()
        #expect(state.lists.isEmpty)
        #expect(state.filters(of: board) == BoardList.Filters(owner: "agent"))
        // Another board's room: the filters stay too; unpaired, they go.
        state.select(StudioFixtures.ccApp)
        #expect(state.filters(of: board) == BoardList.Filters(owner: "agent"))
        state.pair([StudioFixtures.ccApp])
        #expect(state.filters(of: board) == .unfiltered)
    }

    @Test func theModelNarrowsTheBoardPageAndHoldsTheReadersLists() {
        let model = StudioFixtures.model(BoardPageFixtures.state("content"))
        var changes = 0
        model.onChange = { changes += 1 }
        model.filter(board, BoardList.Filters(stuck: true))
        #expect(model.state.filters(of: board) == BoardList.Filters(stuck: true))
        #expect(model.screen.page?.board?.isUpdating == true)
        model.received(BoardPageFixtures.list(BoardPageFixtures.tasks(), filters: BoardList.Filters(stuck: true)))
        #expect(model.screen.page?.board?.isUpdating == false)
        #expect(changes == 2)
    }

    // MARK: - The ways in

    @Test func theRoomAndTheMenuOpenTheBoardPage() throws {
        let state = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: board)
        let room = try #require(StudioPresenter.screen(state, appearance: .system, context: context).room)
        #expect(room.boardPage == LinkRow(text: "453 tasks · Board", voiceOver: "453 tasks. Board", place: .board(board)))
        let menu = MenuPresenter.screen(state, keyed: state.boards, context: context)
        let section = try #require(menu.sections.first { $0.board == board })
        #expect(section.boardPage == MenuRow(text: "Board · 453 tasks", voiceOver: "Board of pow/commitcycle, 453 tasks", action: .open(.board(board))))
        // Not read yet: the page all the same, with no count.
        let loading = StudioState(paired: [board], core: .running(version: "0.1.0"))
        #expect(StudioPresenter.screen(loading, appearance: .system, context: context).room?.boardPage?.text == "Board")
        #expect(MenuPresenter.screen(loading, keyed: [board], context: context).sections.first?.boardPage?.text == "Board")
        // A board whose key stopped working has no way in from the room.
        let notPaired = try #require(StudioFixtures.state(named: "not-paired"))
        #expect(StudioPresenter.screen(notPaired, appearance: .system, context: context).room?.boardPage == nil)
        // Opened, the page shows over the room, and Back goes to the room.
        var opened = state
        opened.open(.board(board))
        #expect(try page(opened).back == BackButton(text: "Back", voiceOver: "Back to pow/commitcycle"))
        // From a task's page over it, Back names the Board page.
        opened.open(.task(board, "CC-1431"))
        let task = try #require(StudioPresenter.screen(opened, appearance: .system, context: context).page)
        #expect(task.back.voiceOver == "Back to Board")
    }
}
