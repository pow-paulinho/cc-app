import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// The audit trail, the files' history and a task's whole history inside the app (CC-33):
/// their places, how the stack holds them, what each page says read, empty, cut and failed,
/// and that every row that names a task opens its page, and each file its history.
@Suite @MainActor struct HistoryPagesTests {
    static let context = StudioFixtures.model(StudioState()).context
    let lists = StudioFixtures.commitcycle
    let app = StudioFixtures.ccApp

    func page(_ state: StudioState) throws -> PageScreen {
        try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
    }

    func page(_ kind: PageFixtures.Kind, _ name: String) throws -> PageScreen {
        try page(PageFixtures.state(kind, name))
    }

    func section(_ page: PageScreen, _ id: String) throws -> PageSection {
        try #require(page.sections.first { $0.id == id }, "\(page.title) has no part \(id): \(page.sections.map(\.id))")
    }

    func rows(_ section: PageSection) -> [PageRow] {
        section.blocks.flatMap { block -> [PageRow] in
            if case .rows(let rows) = block { return rows }
            return []
        }
    }

    func choices(_ section: PageSection) -> [[PageChoice]] {
        section.blocks.compactMap { block in
            if case .choices(let choices) = block { return choices }
            return nil
        }
    }

    func pager(_ section: PageSection) -> PagePager? {
        section.blocks.lazy.compactMap { block -> PagePager? in
            if case .pager(let pager) = block { return pager }
            return nil
        }.first
    }

    func buttons(_ section: PageSection) -> [PageButton] {
        section.blocks.compactMap { block in
            if case .button(let button) = block { return button }
            return nil
        }
    }

    func mores(_ section: PageSection) -> [String] {
        section.blocks.compactMap { block in
            if case .more(let text) = block { return text }
            return nil
        }
    }

    func search(_ section: PageSection) -> PageSearch? {
        section.blocks.lazy.compactMap { block -> PageSearch? in
            if case .search(let search) = block { return search }
            return nil
        }.first
    }

    @Test func eachPageOfCC33IsDrawnInTheEightStatesAndItsOwnAfterThem() {
        #expect(PageFixtures.names(.audit) == PageFixtures.stateNames + ["filtered", "no-match"])
        #expect(PageFixtures.names(.files) == PageFixtures.stateNames)
        #expect(PageFixtures.names(.file) == PageFixtures.stateNames + ["path-not-sent"])
        // No page's own state takes the name of one of the eight.
        for kind in PageFixtures.Kind.allCases {
            #expect(Set(PageFixtures.names(kind)).count == PageFixtures.names(kind).count, "\(kind)")
        }
        #expect(PageFixtures.names(.taskHistory) == PageFixtures.stateNames + ["reading"])
        #expect(PageFixtures.names(.plan) == PageFixtures.stateNames + PageFixtures.planStateNames)
        #expect(PageFixtures.taskPartsStateNames == ["earlier", "reading", "full"])
        for name in PageFixtures.taskPartsStateNames {
            let page = StudioPresenter.screen(PageFixtures.taskPartsState(name), appearance: .system, context: Self.context).page
            #expect(page?.sections.contains { $0.id == "audits" } == true && page?.sections.last?.id == "history", "\(name)")
        }
    }

    // MARK: - Places

    @Test func aQueryLeavesOutEachPartAtItsDefaultSoThatOneQueryHasOneForm() {
        #expect(AuditQuery().page == PageView.AuditQuery())
        #expect(AuditQuery(search: "  drawer \n").page == PageView.AuditQuery(q: "drawer"))
        #expect(AuditQuery(search: "   ").page == PageView.AuditQuery())
        #expect(AuditQuery(kind: .block, notableOnly: true, sort: .recent).page == PageView.AuditQuery(eventKind: .block, notable: true, sort: .recent))
        #expect(AuditQuery(sort: .notable).page.sort == nil)
        // The board takes 100 characters of a search, and the core sends no more.
        #expect(AuditQuery(search: String(repeating: "a", count: 150)).page.q?.count == 100)
        // As the core counts it, in UTF-16 code units, and never inside a character.
        #expect(AuditQuery(search: String(repeating: "\u{1F600}", count: 60)).page.q == String(repeating: "\u{1F600}", count: 50))
        #expect(AuditQuery(search: "a" + String(repeating: "\u{1F600}", count: 60)).page.q?.utf16.count == 99)
        #expect(!AuditQuery().isFiltered && !AuditQuery(sort: .recent).isFiltered)
        #expect(AuditQuery(search: "x").isFiltered && AuditQuery(kind: .close).isFiltered && AuditQuery(notableOnly: true).isFiltered)
    }

    @Test func nextAndPreviousWalkTheBoardsCursorsAndCountTheRowsFromOne() {
        let first = AuditQuery(kind: .block)
        #expect(first.previous == nil && first.start == 1)
        let second = first.next("C2")
        let third = second.next("C3")
        #expect(second.cursor == "C2" && second.earlier == [nil] && second.start == 26)
        #expect(third.start == 51 && third.page.cursor == "C3")
        #expect(third.previous == second && second.previous == first)
        #expect(third.first == first)
        let files = FilesQuery().next("F2")
        #expect(files.start == 51 && files.previous == FilesQuery() && FilesQuery().previous == nil)
    }

    @Test func eachPlaceIsAPageOfItsBoardAndReadsBackFromTheCoresAddress() throws {
        let audit = Place.audit(lists, AuditQuery(search: "drawer", kind: .close))
        let address = try #require(audit.page)
        #expect(address.board == "pow/commitcycle" && address.place == .audit(PageView.AuditQuery(q: "drawer", eventKind: .close)))
        #expect(Place(address) == audit)
        #expect(Place.files(lists).page?.place == .files(cursor: nil))
        #expect(Place.files(lists, FilesQuery().next("F2")).page?.place == .files(cursor: "F2"))
        #expect(Place.file(lists, "core/src/").page?.place == .file("core/src/"))
        for place in [audit, Place.files(lists), Place.file(lists, "a.ts")] {
            #expect(place.board == lists && place.isInApp, "\(place)")
            #expect(PagePresenter.back(to: place).voiceOver.hasPrefix("Back to "), "\(place)")
        }
        // What a page is of, never what it asks for: no search, cursor or path in a log line.
        #expect(address.description == "pow/commitcycle audit trail")
        #expect(Place.file(lists, "secret/path.ts").page?.description == "pow/commitcycle a file's history")
    }

    @Test func anotherSearchFilterOrPageOfAListTakesItsPlaceAndBackGivesFocusToTheRoomsRow() {
        var state = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: lists)
        state.open(.audit(lists))
        state.open(.audit(lists, AuditQuery(kind: .block)))
        state.open(.audit(lists, AuditQuery(kind: .block).next("C2")))
        #expect(state.stack == [.audit(lists, AuditQuery(kind: .block).next("C2"))])
        // A task over the list, then its file's history: each goes over the one under it.
        state.open(.task(lists, "CC-1431"))
        state.open(.file(lists, "a.ts"))
        state.open(.file(lists, "b.ts"))
        #expect(state.stack.count == 4)
        state.back()
        state.back()
        state.back()
        #expect(state.page == .audit(lists, AuditQuery(kind: .block).next("C2")))
        state.back()
        // The room's Audit trail row takes focus back, whatever page of it was shown.
        #expect(state.page == nil && state.closedToRoom == .audit(lists))
        state.open(.files(lists, FilesQuery().next("F2")))
        state.back()
        #expect(state.closedToRoom == .files(lists))
    }

    @Test func theRoomOpensTheAuditTrailAndTheFileHistoryOnceItsBoardIsRead() throws {
        let state = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: lists)
        let room = try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).room)
        #expect(room.audit?.text == "Audit trail" && room.audit?.place == .audit(lists))
        #expect(room.files?.text == "File history" && room.files?.place == .files(lists))
        // A board whose key stopped working shows neither.
        let notPaired = PageFixtures.state(.audit, "not-paired")
        var shown = notPaired
        shown.back()
        let gone = try #require(StudioPresenter.screen(shown, appearance: .system, context: Self.context).room)
        #expect(gone.audit == nil && gone.files == nil)
    }

    // MARK: - The audit trail

    @Test func theAuditTrailShowsTheConsolesTotalsFiltersAndTasksEachOpeningItsPage() throws {
        let page = try page(.audit, "content")
        #expect(page.eyebrow == "pow/commitcycle" && page.title == "Audit trail")
        #expect(page.sections.map(\.title) == ["Recorded totals", "Tasks with history"])
        let totals = try #require(choices(try section(page, "totals")).first)
        #expect(totals.map(\.label) == ["blocks", "reverts", "escalations", "approvals", "refusals", "closes"])
        #expect(totals.map(\.count) == ["12", "2", "7", "5", "1", "41"])
        #expect(totals.map(\.tone) == [.warning, .warning, .info, .success, .danger, .success])
        #expect(totals.allSatisfy { !$0.isSelected })
        #expect(totals[0].place == .audit(lists, AuditQuery(kind: .block)))
        #expect(totals[0].voiceOver == "12 blocks")
        let tasks = try section(page, "tasks")
        let field = try #require(search(tasks))
        #expect(field.placeholder == "Search task or title" && field.label == "Search tasks with history" && field.button == nil)
        #expect(field.place(for: " drawer ") == .audit(lists, AuditQuery(search: "drawer")))
        let sets = choices(tasks)
        #expect(sets.map { $0.map(\.label) } == [["All history", "Notable only"], ["Most notable", "Most recent"]])
        #expect(sets[0].map(\.isSelected) == [true, false] && sets[1].map(\.isSelected) == [true, false])
        #expect(sets[0][1].place == .audit(lists, AuditQuery(notableOnly: true)))
        #expect(sets[1][1].place == .audit(lists, AuditQuery(sort: .recent)))
        let shown = rows(tasks)
        #expect(shown.map(\.eyebrow) == ["CC-1431", "CC-1428", "CC-1419", "CC-1402", "CC-1390", "CC-1388"])
        #expect(shown.map(\.place) == shown.map { Place.task(lists, $0.eyebrow ?? "") })
        #expect(shown[0].chip?.text == "6 notable" && shown[0].chip?.tone == .warning && shown[4].chip == nil)
        #expect(shown[0].lines == ["34 events · last 30\(StudioPresenter.noBreak)min ago"])
        #expect(shown[5].lines.first?.hasPrefix("1 event · ") == true)
        #expect(shown[0].voiceOver.hasPrefix("CC-1431, Show a zone's risk in the task drawer. 34 events, last"))
        let pages = try #require(pager(tasks))
        #expect(pages.label == "1–6 of 6 tasks" && pages.previous == nil && pages.next == nil)
    }

    @Test func aLongTrailSaysTheBoardsCountStopsAt10000AndOpensTheNextPage() throws {
        let tasks = try section(try page(.audit, "long"), "tasks")
        #expect(rows(tasks).count == 25)
        let pages = try #require(pager(tasks))
        #expect(pages.label == "1–25 of 10,000+ tasks")
        let next = AuditQuery().next("WzEsMzQsIjIwMjYtMTItMjAiLCJDQy0xMjAwIl0")
        #expect(pages.previous == nil && pages.next == .audit(lists, next))
    }

    @Test func aFilteredSecondPageKeepsItsFiltersAndAChangeOfThemStartsAgain() throws {
        let page = try page(PageFixtures.state(.audit, "filtered"))
        let query = PageFixtures.filteredQuery
        let totals = try #require(choices(try section(page, "totals")).first)
        #expect(totals.filter(\.isSelected).map(\.label) == ["blocks"])
        // Pressed again, the kind lets go, from the first page, with the other filters kept.
        var cleared = query.first
        cleared.kind = nil
        #expect(totals[0].place == .audit(lists, cleared))
        #expect(totals[0].voiceOver == "12 blocks, the tasks shown")
        let tasks = try section(page, "tasks")
        #expect(search(tasks)?.text == "drawer")
        #expect(choices(tasks).map { $0.filter(\.isSelected).map(\.label) } == [["Notable only"], ["Most recent"]])
        let pages = try #require(pager(tasks))
        #expect(pages.label == "26–27 of 27 tasks" && pages.next == nil)
        #expect(pages.previous == .audit(lists, query.first))
    }

    @Test func aTrailWithNothingRecordedSaysSoAndOneThatMatchesNothingOffersToClearTheFilter() throws {
        let empty = try page(.audit, "empty")
        #expect(empty.empty?.title == "Nothing recorded yet")
        #expect(empty.empty?.text.hasPrefix("The trail fills itself the first time the gate runs") == true)
        #expect(empty.sections.isEmpty)
        let none = try page(PageFixtures.state(.audit, "no-match"))
        #expect(none.empty == nil)
        let tasks = try section(none, "tasks")
        #expect(tasks.blocks.contains(.empty("No task matches")))
        let clear = try #require(choices(tasks).last?.first)
        #expect(clear.label == "Clear the filter" && clear.place == .audit(lists, AuditQuery()))
        #expect(pager(tasks) == nil)
        // A total at nought filters nothing: it is off.
        let totals = try #require(choices(try section(try page(.audit, "content"), "totals")).first)
        var zero = PageFixtures.state(.audit, "content")
        if let address = Place.audit(lists).page {
            zero.receive(
                PageView.Snapshot(
                    page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: StudioFixtures.iso(-9),
                    audit: PageView.AuditPage(totals: .init(block: 3), count: 1, rows: .init(rows: [.init(id: "CC-1", title: "One", total: 3, notable: 3)]))))
        }
        let off = try #require(choices(try section(try page(zero), "totals")).first)
        #expect(totals.allSatisfy { $0.place != nil })
        #expect(off.map { $0.place != nil } == [true, false, false, false, false, false])
    }

    @Test func rowsTheCoreCutToFitItsLineAreSaidUnderTheList() throws {
        var state = PageFixtures.state(.audit, "content")
        var read = try #require(PageFixtures.read(.audit(lists)))
        read.audit?.rows.leftOut = 4
        read.audit?.count = 10
        state.receive(read)
        let tasks = try section(try page(state), "tasks")
        #expect(rows(tasks).count == 6)
        #expect(mores(tasks) == ["4 more tasks on this page not listed here: they did not fit in the core's answer."])
        #expect(pager(tasks)?.label == "1–10 of 10 tasks")
    }

    // MARK: - The files' history

    @Test func theRecentFilesAskAboutAPathAndEachOpensItsHistory() throws {
        let page = try page(.files, "content")
        #expect(page.title == "File history")
        #expect(page.sections.map(\.title) == ["Which tasks changed a file, and why", "Recent files"])
        let field = try #require(search(try section(page, "why")))
        #expect(field.placeholder == "src/billing/charge.ts, or src/billing/ for a folder" && field.button == "Why?")
        #expect(field.label == "File or folder path")
        #expect(field.place(for: "  ") == nil)
        #expect(field.place(for: " src/billing/ ") == .file(lists, "src/billing/"))
        #expect(field.place(for: String(repeating: "a", count: 400)) == .file(lists, String(repeating: "a", count: 300)))
        let recent = try section(page, "recent")
        let shown = rows(recent)
        #expect(shown.count == 5)
        #expect(shown[0].title == "Board.vue" && shown[0].code == ["apps/dashboard/src/views/Board.vue"])
        #expect(shown[0].lines.first == "Last changed by CC-1431 Show a zone's risk in the task drawer")
        #expect(shown[0].lines.last?.hasPrefix("14 tasks · ") == true && shown[4].lines.last?.hasPrefix("1 task · ") == true)
        #expect(shown.map(\.place) == shown.map { Place.file(lists, $0.code[0]) })
        #expect(shown[0].voiceOver.hasSuffix("Opens its history"))
        #expect(pager(recent)?.label == "1–5 of 5 files")
        let long = try section(try self.page(.files, "long"), "recent")
        #expect(pager(long)?.label == "1–50 files")
        #expect(pager(long)?.next == .files(lists, FilesQuery().next("WyIyMDI2LTEyLTIwIiwiQ0MtMTIwMCIsImEvYi5zd2lmdCJd")))
        let empty = try self.page(.files, "empty")
        #expect(empty.empty?.title == "No files recorded yet" && empty.sections.isEmpty)
    }

    @Test func aFoldersHistorySaysWhyEachTaskChangedItAndEachOpensTheTask() throws {
        let page = try page(.file, "content")
        #expect(page.eyebrow == "pow/commitcycle · File history" && page.title == "apps/dashboard/src/views/")
        let tasks = try section(page, "tasks")
        #expect(tasks.title == "Tasks that changed anything under it" && tasks.count == "3")
        let shown = rows(tasks)
        #expect(shown.map(\.place) == [.task(lists, "CC-1431"), .task(lists, "CC-1419"), .task(lists, "CC-1350")])
        #expect(shown[0].lines.first == "Why: The drawer shows the risk of each zone the task declared, as the zone map writes it.")
        #expect(shown[0].code == ["apps/dashboard/src/views/Board.vue", "apps/dashboard/src/views/Zones.vue"])
        #expect(shown[0].chip?.text == "In Review" && shown[0].chip?.tone == .info)
        #expect(shown[1].lines.last == "Files reported by the agent, not taken from a git diff.")
        #expect(!shown[0].lines.contains("Files reported by the agent, not taken from a git diff."))
        // A task the board no longer has: its id, and a state nobody knows.
        #expect(shown[2].title == "CC-1350" && shown[2].chip?.text == "?")
        let long = try section(try self.page(.file, "long"), "tasks")
        #expect(rows(long).count == 40 && long.count == "52")
        #expect(rows(long)[0].lines.contains("4 more files not listed here"))
        // CC-73: every task, a page at a time: the next page is the core's to show.
        #expect(mores(long).isEmpty)
        #expect(
            pager(long)
                == PagePager(
                    label: "1–40 of 52 tasks", showPrevious: nil, showNext: .showMore(.file(lists, PageFixtures.folder), .rows(.tasks, from: 40))))
        let empty = try self.page(.file, "empty")
        #expect(empty.empty?.title == "No task has recorded touching apps/dashboard/src/views/ or anything under it")
        #expect(empty.empty?.text == "Files are recorded at the hand-in and the close: cycle submit, cc_submit with files, and the close.")
    }

    @Test func aPathOrASearchTheCoreWouldNotSendSaysSoNotThatTheBoardIsGone() throws {
        let refused = try page(PageFixtures.state(.file, "path-not-sent"))
        #expect(refused.empty?.title == "CC cannot ask about this path" && refused.empty?.isNotFound == true)
        #expect(refused.sections.isEmpty)
        var state = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: lists)
        let place = Place.audit(lists, AuditQuery(search: "x"))
        state.open(place)
        let address = try #require(place.page)
        state.receive(PageView.Snapshot(page: "", board: address.board, place: address.place, state: .notFound))
        #expect(try page(state).empty?.title == "CC cannot send this search")
        // A board not at its address says so, in the core's words.
        #expect(try page(.file, "not-found").empty?.title == "pow/commitcycle is not at its address")
    }

    // MARK: - A task's whole history

    @Test func aTasksFilesOpenTheirHistory() throws {
        let files = try section(try page(.task, "content"), "files")
        #expect(rows(files).map(\.place) == rows(files).map { Place.file(app, $0.code[0]) })
        #expect(rows(files).allSatisfy { $0.voiceOver.hasSuffix("Opens its history") })
    }

    @Test func showEarlierEventsAsksForTheNextPageAndSaysItIsReading() throws {
        let place = Place.task(app, PageFixtures.doneTask)
        let idle = try section(try page(.taskHistory, "content"), "history")
        #expect(buttons(idle) == [PageButton(label: "Show earlier events", action: .showMore(place, .history))])
        #expect(mores(idle).isEmpty)
        let reading = try section(try page(PageFixtures.state(.taskHistory, "reading")), "history")
        #expect(buttons(reading).map(\.label) == ["Loading…"] && buttons(reading).allSatisfy(\.isBusy))
        #expect(buttons(reading).first?.voiceOver == "Loading earlier events")
        // CC-73: 200 events paged back from the newest: over them, that newer ones are not listed
        // and the button that shows them again; under them, the button that pages back further.
        let paged = try section(try page(.taskHistory, "long"), "history")
        #expect(rows(paged).count == 200)
        #expect(
            buttons(paged) == [
                PageButton(label: "Show the newest events", action: .showMore(place, .newest)),
                PageButton(label: "Show earlier events", action: .showMore(place, .history)),
            ])
        #expect(mores(paged) == ["Events newer than these are not listed here."])
        #expect(paged.blocks.first == .more("Events newer than these are not listed here."))
        // No word of the console: the app pages back to the first event.
        #expect(paged.blocks.allSatisfy { "\($0)".range(of: "console") == nil })
        // A task whose every event is shown: nothing under them.
        let content = try section(try page(.task, "content"), "history")
        #expect(buttons(content).isEmpty && mores(content).isEmpty)
        // The long task's newest page, with older events on the board: the button.
        #expect(buttons(try section(try page(.task, "long"), "history")).map(\.label) == ["Show earlier events"])
    }

    @Test func aPageTheCoreCutToFitShowsItsNewestEventsAgainWhenAsked() throws {
        // CC-73: the core cut the newest events to fit its line, and says newer ones are not listed.
        var task = PageFixtures.doneTaskPage()
        task.history = PageView.History(rows: task.history.rows, more: false, newer: true)
        task.cut = true
        let state = PageFixtures.state(.taskHistory, "content")
        var cut = state
        let place = Place.task(app, PageFixtures.doneTask)
        let address = try #require(place.page)
        cut.receive(
            PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: StudioFixtures.iso(-9), task: task))
        let history = try section(try page(cut), "history")
        #expect(buttons(history) == [PageButton(label: "Show the newest events", action: .showMore(place, .newest))])
        #expect(mores(history) == ["Events newer than these are not listed here."])
    }

    @Test func aDoneTasksAuditRecordIsReadOnlyWhenAskedAndShownWhole() throws {
        let place = Place.task(app, PageFixtures.doneTask)
        let content = try page(.taskHistory, "content")
        #expect(content.sections.map(\.id).suffix(2) == ["audits", "history"])
        let ask = try section(content, "audits")
        #expect(ask.title == "Audit record" && buttons(ask) == [PageButton(label: "Show the audit record", action: .showMore(place, .audits))])
        let reading = try section(try page(PageFixtures.state(.taskHistory, "reading")), "audits")
        #expect(buttons(reading).map(\.label) == ["Loading…"] && buttons(reading).first?.isBusy == true)
        let read = try section(try page(.taskHistory, "long"), "audits")
        #expect(read.title == "Audit records" && read.count == "3")
        let headings = read.blocks.compactMap { block -> String? in
            if case .subheading(let text) = block { return text }
            return nil
        }
        #expect(headings.count == 2 && headings.allSatisfy { $0.hasPrefix("Closed ") && $0.hasSuffix(" by owner@example.com") })
        let texts = read.blocks.compactMap { block -> String? in
            if case .text(let text) = block { return text }
            return nil
        }
        #expect(texts.count == 2 && texts.allSatisfy { $0.hasPrefix("---\ntask: CC-9\n") })
        #expect(mores(read) == ["1 older record not listed here: the board's export holds them."])
        let none = try section(try page(.taskHistory, "empty"), "audits")
        #expect(none.blocks == [.empty("The board holds no audit record for this task.")])
        // A task not Done has no record to show, and no button.
        #expect(try page(.task, "content").sections.allSatisfy { $0.id != "audits" })
    }

    @MainActor final class Asked {
        var lines: [String] = []
        var parts: [MoreOfPage] = []
    }

    @Test func theButtonsAskForMoreAndOpenNothing() {
        let asked = Asked()
        let actions = StudioActions(
            open: { asked.lines.append("open \($0)") }, readAgain: { _ in }, showPairing: {}, setAppearance: { _ in },
            showMore: { place, part in
                asked.lines.append("more of \(place)")
                asked.parts.append(part)
            })
        let place = Place.task(app, PageFixtures.doneTask)
        actions.perform(.showMore(place, .audits))
        actions.perform(.showMore(place, .history))
        // CC-73: the newest events, and a page of a list.
        actions.perform(.showMore(place, .newest))
        actions.perform(.showMore(place, .rows(.files, from: 100)))
        #expect(asked.lines == Array(repeating: "more of \(place)", count: 4))
        #expect(asked.parts == [.audits, .history, .newest, .rows(.files, from: 100)])
        // The default does nothing: a model built without it reads nothing more.
        StudioActions.none.perform(.showMore(place, .history))
    }
}
