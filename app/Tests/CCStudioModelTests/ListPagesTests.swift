import CCBoardView
import CCFixtures
import Foundation
import Testing

@testable import CCStudioModel

/// CC-72: every row of every list, a page at a time: the Board page's columns past 30, with
/// the filters applied; the access requests past 60, the zones past 60, the plans past 50 and
/// a plan's items past 60, each turned with Previous and Next; and nothing that says to narrow
/// the filters or to use the console. The pages are the fixtures', which page as the core does;
/// the core's own tests pin how it pages.
@Suite @MainActor struct ListPagesTests {
    let board = BoardPageFixtures.board
    let context = StudioFixtures.model(StudioState()).context

    /// The page a state shows.
    func page(_ state: StudioState) throws -> PageScreen {
        try #require(StudioPresenter.screen(state, appearance: .system, context: context).page)
    }

    /// The Board page of a named state.
    func board(_ name: String) throws -> PageScreen {
        try page(BoardPageFixtures.state(name))
    }

    /// A column, by its title.
    func column(_ page: PageScreen, _ title: String) throws -> PageSection {
        try #require(page.sections.first { $0.title == title })
    }

    func rows(_ section: PageSection) -> [PageRow] {
        section.blocks.flatMap { block -> [PageRow] in
            if case .rows(let rows) = block { return rows }
            return []
        }
    }

    func pagers(_ page: PageScreen) -> [ListPager] {
        page.sections.flatMap(\.blocks).compactMap { block in
            if case .listPager(let pager) = block { return pager }
            return nil
        }
    }

    /// Every line under a list a page says, of every part.
    func mores(_ page: PageScreen) -> [String] {
        page.sections.flatMap(\.blocks).compactMap { block in
            if case .more(let text) = block { return text }
            return nil
        }
    }

    /// What a page says of its lists, in its own words rather than the board's: each line under
    /// a list, each empty list's words and each pager's.
    func said(_ page: PageScreen) -> String {
        page.sections.flatMap(\.blocks).compactMap { block -> String? in
            switch block {
            case .more(let text), .empty(let text): text
            case .listPager(let pager): "\(pager.label) \(pager.voiceOver)"
            default: nil
            }
        }.joined(separator: " ")
    }

    // MARK: - The Board page's columns

    @Test func aColumnPastOnePageTurnsToEachOfItsPagesAndNothingSaysToNarrowTheFilters() throws {
        var state = BoardPageFixtures.state("long")
        let first = try page(state)
        let done = try column(first, "Done")
        #expect(rows(done).map(\.id) == (0..<30).map { "CC-\(14_000 + $0)" })
        #expect(done.count == "75")
        // Next turns the column: the core is asked for its second page, and the first stays
        // shown, as being read again, until it answers.
        let next = try #require(pagers(first).first?.next)
        #expect(next == .column(board, .done, page: 1))
        state.turn(next)
        #expect(state.pages(of: board) == BoardList.Pages(done: 1))
        #expect(state.listShown == BoardList.Address(board: board.description, pages: BoardList.Pages(done: 1)))
        let turning = try page(state)
        #expect(turning.board?.isUpdating == true && turning.lastRead == "Updating…")
        #expect(rows(try column(turning, "Done")).count == 30)
        // The core's answer: the next thirty, with Previous and Next.
        state.receive(BoardPageFixtures.list(BoardPageFixtures.longTasks(), filters: .unfiltered, pages: state.pages(of: board)))
        let second = try page(state)
        #expect(second.board?.isUpdating == false)
        #expect(rows(try column(second, "Done")).map(\.id) == (30..<60).map { "CC-\(14_000 + $0)" })
        #expect(
            pagers(second) == [
                ListPager(
                    label: "31–60 of 75", voiceOver: "Done, tasks 31 to 60 of 75", previous: .column(board, .done, page: 0),
                    next: .column(board, .done, page: 2))
            ])
        // The fixture's state is the same page.
        #expect(try board("next-page").sections == second.sections)
        // The last page: the rest, with Previous alone.
        state.turn(.column(board, .done, page: 2))
        state.receive(BoardPageFixtures.list(BoardPageFixtures.longTasks(), filters: .unfiltered, pages: state.pages(of: board)))
        let last = try page(state)
        #expect(rows(try column(last, "Done")).map(\.id) == (60..<75).map { "CC-\(14_000 + $0)" })
        #expect(pagers(last).map(\.label) == ["61–75 of 75"])
        #expect(pagers(last).first?.next == nil)
        #expect(pagers(last).first?.voiceOver(of: "Previous") == "Previous page. Done, tasks 61 to 75 of 75")
        // Back to its first: the page named by naming none.
        state.turn(.column(board, .done, page: 0))
        #expect(state.pages(of: board) == .first)
        // No column says to narrow the filters or to use the console, nor that it lists less.
        for name in BoardPageFixtures.stateNames {
            let shown = try page(BoardPageFixtures.state(name))
            #expect(!said(shown).contains("narrow the filters") && !said(shown).contains("console"), "\(name)")
            #expect(mores(shown).isEmpty, "\(name)")
        }
    }

    @Test func aColumnPastOnePageWithTheFiltersAppliedCountsWhatTheFiltersKeepAndTheirChangeTurnsItToItsFirst() throws {
        var state = BoardPageFixtures.state("long")
        // The first forty Done tasks, and some after, hold 'zone' in their titles.
        var tasks = BoardPageFixtures.longTasks()
        for index in tasks.indices where tasks[index].state == .done && Int(tasks[index].row.id.dropFirst(3))! < 14_040 {
            tasks[index].row.title = "A zone of the map, \(index)"
        }
        let filters = BoardList.Filters(query: "zone")
        state.filter(board, filters)
        state.receive(BoardPageFixtures.list(tasks, filters: filters))
        let kept = tasks.filter { $0.state == .done && $0.row.title.lowercased().contains("zone") }.count
        #expect(kept > BoardList.columnRows && kept < 75)
        let page = try page(state)
        let done = try column(page, "Done")
        #expect(done.count == "\(kept)")
        #expect(pagers(page).map(\.label) == ["1–30 of \(kept)"])
        // Turned, then the filters change: each column goes back to its first page.
        state.turn(.column(board, .done, page: 1))
        #expect(state.listShown?.pages == BoardList.Pages(done: 1))
        #expect(state.listShown?.filters == filters)
        state.filter(board, BoardList.Filters(query: "zone", owner: "a-person-with-a-long-address-at-the-company"))
        #expect(state.pages(of: board) == .first)
        // The same filters again keep the page.
        state.turn(.column(board, .done, page: 1))
        state.filter(board, BoardList.Filters(query: "zone", owner: "a-person-with-a-long-address-at-the-company"))
        #expect(state.pages(of: board) == BoardList.Pages(done: 1))
    }

    @Test func thePagesAColumnIsTurnedToAreKeptWhileItsBoardPageIsOpenAndForgottenOnceItCloses() {
        var state = BoardPageFixtures.state("long")
        state.turn(.column(board, .done, page: 1))
        // A task's page over it keeps them, and the reader asks for no lists meanwhile.
        state.open(.task(board, "CC-14031"))
        #expect(state.pages(of: board) == BoardList.Pages(done: 1))
        #expect(state.listShown == nil)
        state.back()
        #expect(state.listShown?.pages == BoardList.Pages(done: 1))
        // Back to the room: forgotten, and the next visit shows every first page.
        state.back()
        #expect(state.pages(of: board) == .first && state.boardPages.isEmpty)
        // A Board page not open is not turned.
        state.turn(.column(board, .done, page: 3))
        #expect(state.boardPages.isEmpty)
    }

    // MARK: - The merged chip

    @Test func theMergedChipCountsTheTasksInReviewWhosePullRequestsAllMergedAsTheConsoleDoes() throws {
        let flagged = try board("flags")
        let bar = try #require(flagged.board)
        let merged = try #require(bar.stats.first { $0.id == "merged" })
        #expect(bar.stats.map(\.id) == ["open", "in-review", "merged", "in-progress", "todo", "triage"])
        // Of the three tasks in review, one has every pull request merged.
        #expect(bar.stats.map(\.value) == ["14", "3", "1", "3", "5", "3"])
        #expect(merged.label == "in review with PR merged")
        #expect(merged.voiceOver == "1 in review with PR merged")
        // Its count in the warning colour while it counts any task, as the console's.
        #expect(bar.stats.map(\.isWarning) == [false, false, true, false, false, false])
        #expect(merged.filters == BoardList.Filters(merged: true))
        #expect(!merged.isOn)

        // Pressed: the lists narrow to it, the counts stay the whole board's, and it counts as
        // one filter.
        let pressed = try board("merged-chip")
        let chips = try #require(pressed.board)
        #expect(chips.stats.map(\.isOn) == [false, false, true, false, false, false])
        #expect(chips.stats.map(\.value) == bar.stats.map(\.value))
        #expect(chips.active == "1 filter")
        #expect(chips.shown == "1 of 19 shown")
        #expect(rows(try column(pressed, "In Review")).map(\.id) == ["CC-1419"])
        #expect(rows(try column(pressed, "Todo")).isEmpty)
        // Pressed again it lets go; a state's chip takes its place, as the console holds one.
        #expect(chips.stats[2].filters == .unfiltered)
        #expect(chips.stats[1].filters == BoardList.Filters(state: .inReview))
        #expect(chips.stats[0].filters == .unfiltered)
        var state = BoardPageFixtures.state("merged-chip")
        state.filter(board, chips.stats[1].filters)
        #expect(state.filters(of: board) == BoardList.Filters(state: .inReview))
        let review = try #require(try page(state).board)
        #expect(review.stats[2].filters == BoardList.Filters(merged: true))
        #expect(BoardPagePresenter.activeCount(BoardList.Filters(merged: true)) == 1)
    }

    @Test func untilTheBoardsTaskFactsAreReadTheMergedChipSaysItIsNotReadYetAndNoneIsNoWarning() throws {
        var state = BoardPageFixtures.state("flags")
        var list = BoardPageFixtures.list(BoardPageFixtures.flaggedTasks(), filters: .unfiltered)
        list.stats?.merged = nil
        state.receive(list)
        let unread = try #require(try page(state).board?.stats.first { $0.id == "merged" })
        #expect(unread.value == "—")
        #expect(unread.voiceOver == "in review with PR merged, not read yet")
        #expect(!unread.isWarning)
        list.stats?.merged = 0
        state.receive(list)
        let none = try #require(try page(state).board?.stats.first { $0.id == "merged" })
        #expect(none.value == "0" && !none.isWarning)
    }

    // MARK: - The console's card flags on the Board page

    @Test func eachCardCarriesTheConsolesFlagsThatApplyEachWithAVoiceOverLabelAndACardWithNoneCarriesNone() throws {
        let page = try board("flags")
        let cards = Dictionary(uniqueKeysWithValues: page.sections.flatMap { rows($0) }.map { ($0.id, $0) })
        func flags(_ id: String) -> [Chip] { cards[id]?.flags ?? [] }
        #expect(flags("CC-1419") == [Chip(text: "PR merged", tone: .primary, voiceOver: "Flag: every pull request merged")])
        #expect(
            flags("CC-1425") == [
                Chip(text: "1 PR open", tone: .success, voiceOver: "Flag: 1 pull request open"),
                Chip(text: "Needs attention", tone: .warning, voiceOver: "Flag: needs attention"),
            ])
        #expect(flags("CC-1426") == [Chip(text: "No PR in 14 days", tone: .warning, voiceOver: "Flag: no pull request in 14 days")])
        #expect(flags("CC-1431") == [Chip(text: "2 PR open", tone: .success, voiceOver: "Flag: 2 pull requests open")])
        #expect(flags("CC-1428") == [Chip(text: "Grant expired", tone: .warning, voiceOver: "Flag: grant expired")])
        #expect(flags("CC-1449") == [Chip(text: ".md diverges", tone: .warning, voiceOver: "Flag: its .md record says another state")])
        // A task with none: none, however it is stuck or held.
        for id in ["CC-1452", "CC-1446", "CC-1440", "CC-1417", "CC-1398"] {
            #expect(flags(id).isEmpty, "\(id)")
        }
        // VoiceOver says each after the state, once: a grant line that says it expired says it.
        #expect(cards["CC-1425"]?.voiceOver.hasPrefix("CC-1425, Hand-in notes keep their headings in review, In Review, 1 pull request open, needs attention, ") == true)
        let expired = try #require(cards["CC-1428"]?.voiceOver)
        #expect(expired.components(separatedBy: "rant expired").count == 2, "\(expired)")
        #expect(cards["CC-1449"]?.voiceOver.hasPrefix("CC-1449, Search finds a task by its plan item, Todo, its .md record says another state, ") == true)
        #expect(cards["CC-1452"]?.voiceOver.hasPrefix("CC-1452, Show who decided a request on its card, Triage, paulo") == true)
    }

    @Test func eachFlagIsTheConsolesInItsOrderWithItsWordsItsColourAndWhatVoiceOverSays() {
        let now = context.now
        let later = StudioFixtures.iso(60)
        let past = StudioFixtures.iso(-60)
        // In the console's order, whatever the order of the board's signals.
        #expect(
            TaskFlag.of(state: "In Review", signals: [.diverges, .noPR, .attention, .merged], openPrs: 2, grantExpires: past, now: now)
                == [.merged, .open(2), .attention, .noPR, .diverges])
        // A grant expired only In Progress, at its very time and after it.
        #expect(TaskFlag.of(state: "In Progress", signals: [], openPrs: nil, grantExpires: past, now: now) == [.grantExpired])
        #expect(TaskFlag.of(state: "In Progress", signals: [], openPrs: nil, grantExpires: StudioFixtures.iso(0), now: now) == [.grantExpired])
        #expect(TaskFlag.of(state: "In Progress", signals: [], openPrs: nil, grantExpires: later, now: now).isEmpty)
        #expect(TaskFlag.of(state: "Todo", signals: [], openPrs: nil, grantExpires: past, now: now).isEmpty)
        // No pull request open, or none known: no flag.
        #expect(TaskFlag.of(state: "Todo", signals: [], openPrs: 0, grantExpires: nil, now: now).isEmpty)
        #expect(TaskFlag.of(state: "Todo", signals: [], openPrs: nil, grantExpires: nil, now: now).isEmpty)
        // The console's words, colours and what VoiceOver says of each.
        let all: [TaskFlag] = [.merged, .open(1), .open(1_234), .attention, .noPR, .grantExpired, .diverges]
        #expect(all.map { $0.text(context) } == ["PR merged", "1 PR open", "1,234 PR open", "Needs attention", "No PR in 14 days", "Grant expired", ".md diverges"])
        #expect(all.map(\.tone) == [.primary, .success, .success, .warning, .warning, .warning, .warning])
        #expect(
            all.chips(context).map(\.voiceOver) == [
                "Flag: every pull request merged", "Flag: 1 pull request open", "Flag: 1,234 pull requests open", "Flag: needs attention",
                "Flag: no pull request in 14 days", "Flag: grant expired", "Flag: its .md record says another state",
            ])
        #expect(BoardView.Signal.allCases.map(TaskFlag.init) == [.merged, .attention, .noPR, .diverges])
        // Said once: what a row says already is not said again, whatever its case.
        #expect([TaskFlag.grantExpired, .open(2)].spoken(context, besides: ["Grant expired"]) == ["2 pull requests open"])
    }

    // MARK: - The room's rows, the menu's and the task page's

    @Test func theRoomsRowsTheMenusAndTheTaskPagesHeadCarryTheFlagsThatApply() throws {
        let expired = BoardView.Grant.granted(expires: StudioFixtures.iso(-25 * 60), zones: .init(rows: []))
        let working = BoardView.InProgressTask(id: "CC-12", title: "The signing", grant: expired, signals: [.diverges], openPrs: 1)
        let row = StudioPresenter.taskRow(working, board: board, context: context)
        #expect(row.flags.map(\.text) == ["1 PR open", "Grant expired", ".md diverges"])
        // VoiceOver says the grant's line once.
        #expect(row.voiceOver == "CC-12, The signing, In Progress, Grant expired, 1 pull request open, its .md record says another state")
        let quiet = BoardView.InProgressTask(
            id: "CC-13", title: "The notarizing", grant: .granted(expires: StudioFixtures.iso(3600), zones: .init(rows: [])))
        #expect(StudioPresenter.taskRow(quiet, board: board, context: context).flags.isEmpty)
        #expect(StudioPresenter.taskRow(quiet, board: board, context: context).voiceOver == "CC-13, The notarizing, In Progress, Grant · 1h left")
        let review = BoardView.ReviewTask(id: "CC-10", title: "The mark", updatedAt: StudioFixtures.iso(-3600), signals: [.attention], openPrs: 3)
        #expect(StudioPresenter.reviewRow(review, board: board, context: context).flags.map(\.text) == ["3 PR open", "Needs attention"])

        // The menu: its rows read the board's view, a task In Progress's grant with them.
        var view = StudioFixtures.commitcycleView()
        view.inProgress = BoardView.Rows(rows: [working, quiet])
        view.inReview = BoardView.Rows(rows: [review])
        let state = StudioFixtures.read([view], showing: board)
        let menu = MenuPresenter.screen(state, keyed: state.boards, context: context)
        let texts = menu.sections.flatMap(\.rows).map(\.text)
        #expect(texts.contains("CC-10 · The mark · In Review · 3 PR open · Needs attention"), "\(texts)")
        #expect(texts.contains("CC-12 · The signing · In Progress · 1 PR open · Grant expired · .md diverges"), "\(texts)")
        #expect(texts.contains("CC-13 · The notarizing · In Progress"), "\(texts)")
        let voices = menu.sections.flatMap(\.rows).map(\.voiceOver)
        #expect(voices.contains("CC-12, The signing, In Progress, 1 pull request open, grant expired, its .md record says another state"))

        // The task page's head: after the state, in the console's order.
        var task = PageFixtures.completeTask("held")
        task.state = "In Progress"
        task.signals = [.diverges]
        task.openPrs = 2
        task.grant = expired
        let flags = PagePresenter.flags(task, context: context)
        #expect(flags == [.open(2), .grantExpired, .diverges])
        let head = try page(PageFixtures.state(plan: PageFixtures.plan(named: "content"))).chips
        #expect(!head.contains { $0.voiceOver.hasPrefix("Flag:") })
        var shown = PageFixtures.state(.task, "content")
        let address = try #require(PageFixtures.place(.task).page)
        var read = PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: StudioFixtures.iso(-9))
        read.task = task
        shown.receive(read)
        let chips = try page(shown).chips
        #expect(chips.first?.text == "In Progress")
        #expect(chips.filter { $0.voiceOver.hasPrefix("Flag: ") }.map(\.text) == ["2 PR open", "Grant expired", ".md diverges"])
        // A task with none carries none.
        let plain = try page(PageFixtures.state(.task, "content")).chips
        #expect(!plain.contains { $0.voiceOver.hasPrefix("Flag: ") })
    }

    // MARK: - The access requests, the zones, the plans and a plan's items

    @Test func theLongListsOfEachPageShowTheirFirstPageWithNextPastTheirOldCut() throws {
        let lists = StudioFixtures.commitcycle
        // Requests: sixty a page, of the seventy-four.
        let requests = try page(PageFixtures.state(.requests, "long"))
        #expect(pagers(requests).map(\.label) == ["1–60 of 74"])
        #expect(pagers(requests).first?.next == .list(.requests(lists), page: 1))
        // Zones: sixty a page, of the sixty-five.
        let zones = try page(PageFixtures.state(.zones, "long"))
        #expect(pagers(zones).map(\.label) == ["1–60 of 65"])
        // Plans: fifty a page, of the seventy-five.
        let plans = try page(PageFixtures.state(.plans, "long"))
        #expect(
            pagers(plans) == [
                ListPager(label: "1–50 of 75", voiceOver: "Plans, plans 1 to 50 of 75", previous: nil, next: .list(.plans(lists), page: 1))
            ])
        #expect(plans.sections.first?.count == "75")
        for page in [requests, zones, plans] {
            #expect(!said(page).contains("not listed here") && !said(page).contains("console"), "\(page.title)")
        }
        // A list one page holds has no pager.
        for kind in [PageFixtures.Kind.requests, .zones, .plans, .plan] {
            #expect(pagers(try page(PageFixtures.state(kind, "content"))).isEmpty, "\(kind)")
        }
    }

    @Test func aListOfAPageTurnsAsTheBoardPagesColumnsDoAndThePageShowsTheLastReadAsBeingReadAgain() throws {
        let lists = StudioFixtures.commitcycle
        let place = Place.zones(lists)
        let address = try #require(place.page)
        var state = PageFixtures.state(.zones, "long")
        #expect(state.listPage(of: place) == 0)
        state.turn(.list(place, page: 1))
        #expect(state.listPage(of: place) == 1)
        #expect(state.listPages == [address: 1])
        // What was read stays, as being read again, until the core answers for the page.
        #expect(state.read(place)?.updating == true)
        #expect(try page(state).lastRead == "Updating…")
        // The second page: the last zones, with Previous.
        var read = try #require(PageFixtures.read(place))
        let zones = try #require(read.zones).rows
        read.zones = PageView.Rows(rows: zones, leftOut: 60, from: 60)
        state.receive(read)
        #expect(state.read(place)?.updating == false)
        let second = try page(state)
        let all = 60 + zones.count
        #expect(
            pagers(second) == [
                ListPager(
                    label: "61–\(all) of \(all)", voiceOver: "Zone map, zones 61 to \(all) of \(all)", previous: .list(place, page: 0), next: nil)
            ])
        // The same page again changes nothing; a page before the first is the first.
        state.turn(.list(place, page: 1))
        #expect(state.read(place)?.updating == false)
        state.turn(.list(place, page: -3))
        #expect(state.listPages.isEmpty)
        // A page the stack does not hold is not turned; one closed forgets its list's page.
        state.turn(.list(.plans(lists), page: 2))
        #expect(state.listPages.isEmpty)
        state.turn(.list(place, page: 1))
        state.back()
        #expect(state.listPages.isEmpty)
        // Another board's room, or another world, forgets them too.
        var other = PageFixtures.state(.requests, "long")
        other.turn(.list(.requests(lists), page: 1))
        other.select(StudioFixtures.ccApp)
        #expect(other.listPages.isEmpty)
    }

    @Test func aPlanLongerThanAPageShowsItsItemsAPageAtATimeEachPhaseSayingWhatOtherPagesHoldOfIt() throws {
        let place = PageFixtures.place(.plan)
        guard case .plan(let planBoard, _) = place else { Issue.record("not a plan: \(place)"); return }
        // The second page of seventy-five items: the pages' phase goes on from the page before.
        let state = PageFixtures.state(.plan, "next-page")
        #expect(state.listPage(of: place) == 1)
        let second = try page(state)
        let phase = try #require(second.sections.first { $0.id == "phase-pages" })
        #expect(phase.blocks.first == .text("Each page of the console, drawn in the window."))
        #expect(phase.blocks.dropFirst().first == .more("10 earlier items of this phase come before this page"))
        #expect(rows(phase).filter { $0.title.hasSuffix("inside the app, read-only") }.count == 15)
        let pages = try #require(second.sections.first { $0.id == "item-pages" })
        #expect(pages.title == "Items on other pages")
        #expect(
            pages.blocks == [
                .listPager(
                    ListPager(
                        label: "Items 61–75 of 75 · page 2 of 2", voiceOver: "P-1, items 61 to 75 of 75, page 2 of 2",
                        previous: .list(.plan(planBoard, "P-1"), page: 0), next: nil))
            ])
        #expect(!second.sections.contains { $0.id == "phases-more" })
        // The first page: the phase stops where the page does, and says how many come after.
        var plan = PageFixtures.plan(named: "next-page")
        plan.phases = PageView.Rows(
            rows: plan.phases.rows.map { phase in
                var phase = phase
                phase.items = PageView.Rows(rows: Array(phase.items.rows.prefix(10)), leftOut: 15)
                return phase
            }, leftOut: 2)
        plan.itemPages = PageView.ItemPages(at: 0, of: 2, from: 0, items: 75)
        let first = try page(PageFixtures.state(plan: plan))
        let stopped = try #require(first.sections.first { $0.id == "phase-pages" })
        #expect(stopped.blocks.contains(.more("15 more items of this phase come after this page")))
        #expect(!stopped.blocks.contains { if case .more(let text) = $0 { return text.contains("before") } else { return false } })
        #expect(pagers(first).map(\.label) == ["Items 1–10 of 75 · page 1 of 2"])
        #expect(pagers(first).first?.next == .list(.plan(planBoard, "P-1"), page: 1))
        // A page that holds phases with no item says only where it is.
        plan.phases = PageView.Rows(rows: [PageView.Phase(key: "later", heading: "Phase 4 · Later", items: .init(rows: []))], leftOut: 3)
        plan.itemPages = PageView.ItemPages(at: 1, of: 2, from: 75, items: 75)
        #expect(pagers(try page(PageFixtures.state(plan: plan))).map(\.label) == ["Page 2 of 2"])
    }
}
