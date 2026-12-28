import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// The Studio's pages: the stack a person opens them on, and what each says in each state.
@Suite @MainActor struct PageStackTests {
    let room = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: StudioFixtures.ccApp)
    let app = StudioFixtures.ccApp
    let other = StudioFixtures.commitcycle

    @Test func aPageOpensOverItsBoardsRoomAndBackShowsWhatWasUnderIt() {
        var state = room
        #expect(state.page == nil && state.openPages.isEmpty)
        state.open(.plan(app, "P-1"))
        state.open(.task(app, "CC-14"))
        #expect(state.page == .task(app, "CC-14"))
        #expect(state.openPages.map(\.description) == ["pow/cc-app plan P-1", "pow/cc-app task CC-14"])
        state.back()
        #expect(state.page == .plan(app, "P-1"))
        state.back()
        #expect(state.page == nil && state.shown == app)
        // Back with no page does nothing.
        state.back()
        #expect(state.page == nil && state.shown == app)
    }

    @Test func aPageAlreadyOpenClosesThePagesOverItAndAnotherBoardsPageStartsAgain() {
        var state = room
        state.open(.plans(app))
        state.open(.plan(app, "P-1"))
        state.open(.task(app, "CC-14"))
        state.open(.plans(app))
        #expect(state.stack == [.plans(app)])
        state.open(.requests(other))
        #expect(state.shown == other && state.stack == [.requests(other)])
        // A room shows its board with no page over it.
        state.open(.task(other, "CC-1431"))
        state.open(.room(other))
        #expect(state.page == nil && state.stack.isEmpty && state.shown == other)
        // A board pressed in the sidebar shows its room.
        state.open(.zones(other))
        state.select(other)
        #expect(state.page == nil)
        // github.com is not a place in the window; no place is the console's (CC-41).
        state.open(.githubLink(GitHubLink(board: app, repository: "pow/cc-app", target: .pullRequest(7))!))
        #expect(state.page == nil && state.shown == other)
    }

    @Test func theStackHoldsEightPagesAndLetsGoOfTheFirstOpened() {
        var state = room
        for index in 1...10 {
            state.open(.task(app, "CC-\(index)"))
        }
        #expect(state.stack.count == StudioState.stackAtMost)
        #expect(state.stack.first == .task(app, "CC-3") && state.stack.last == .task(app, "CC-10"))
    }

    @Test func whatTheCoreReadIsKeptOnlyWhileThePageIsOpenAndAReopenedPageKeepsItUntilItsReadSettles() throws {
        var state = room
        let task = Place.task(app, "CC-14")
        let address = try #require(task.page)
        state.open(task)
        var read = PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: StudioFixtures.iso(-5))
        read.task = PageFixtures.task()
        state.receive(read)
        #expect(state.read(task)?.task?.title == read.task?.title)
        // A page nobody holds open is not kept.
        state.receive(PageView.Snapshot(page: "page-2", board: address.board, place: .zones, state: .content, zones: .init(rows: [])))
        #expect(state.pages.count == 1)
        // The core opened the page again: it says loading, and what was read stays, being read again.
        state.receive(PageView.Snapshot(page: "page-7", board: address.board, place: address.place, state: .loading))
        #expect(state.read(task)?.task == read.task && state.read(task)?.updating == true)
        // Closed: forgotten.
        state.back()
        #expect(state.pages.isEmpty)
    }

    @Test func theModelOpensAndGoesBackAndTheScreenShowsThePageInPlaceOfTheRoom() {
        let model = StudioFixtures.model(room)
        model.open(.zones(other))
        #expect(model.screen.page?.title == "Zone map")
        #expect(model.screen.page?.back.voiceOver == "Back to pow/commitcycle")
        model.open(.plans(other))
        #expect(model.screen.page?.back.voiceOver == "Back to Zone map")
        model.back()
        model.back()
        #expect(model.screen.page == nil && model.screen.room?.board == other)
    }

    @Test func aBoardUnpairedLetsGoOfItsPagesAndPairedAgainOpensOnItsRoom() throws {
        var state = room
        let task = Place.task(app, "CC-14")
        let address = try #require(task.page)
        state.open(.plan(app, "P-1"))
        state.open(task)
        var read = PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .content)
        read.task = PageFixtures.task()
        state.receive(read)
        state.showMore(.inProgress, of: app)
        try #require(state.pages.count == 1 && state.rows[app] != nil)
        // Unpaired in the Keychain: nothing of its pages or its rows is held any more.
        state.pair([other])
        #expect(state.stack.isEmpty && state.pages.isEmpty && state.rows[app] == nil)
        // And by the core.
        var again = room
        again.open(task)
        again.receive(read)
        again.remove(app.description)
        #expect(again.stack.isEmpty && again.pages.isEmpty && again.page == nil)
        // Paired again, it opens on its room.
        state.pair([app, other])
        #expect(state.shown == app && state.page == nil && state.read(task) == nil)
        // Another board's pages stay as they were when one is unpaired.
        var kept = room
        kept.open(.zones(other))
        kept.pair([other])
        kept.remove(app.description)
        #expect(kept.page == .zones(other))
    }

    @Test func backToTheRoomGivesFocusBackToTheRowThatOpenedThePage() {
        let model = StudioFixtures.model(room)
        model.open(.task(app, "CC-14"))
        model.open(.plan(app, "P-1"))
        #expect(model.screen.focusOnReturn == nil)
        // Back to a page: its title takes focus, as a page opened does.
        model.back()
        #expect(model.screen.page != nil && model.screen.focusOnReturn == nil)
        // Back to the room: the row that opened the task.
        model.back()
        #expect(model.screen.page == nil && model.screen.focusOnReturn == .task(app, "CC-14"))
        // Anything opened or pressed after it ends it.
        model.open(.zones(app))
        model.back()
        #expect(model.screen.focusOnReturn == .zones(app))
        model.select(other)
        #expect(model.screen.focusOnReturn == nil)
        model.open(.requests(other))
        model.back()
        model.open(.room(other))
        #expect(model.screen.focusOnReturn == nil)
    }
}

@Suite @MainActor struct PagePresenterTests {
    static let context = StudioFixtures.model(StudioState()).context

    func screen(_ kind: PageFixtures.Kind, _ name: String) throws -> PageScreen {
        let state = PageFixtures.state(kind, name)
        return try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
    }

    /// After each kind, the test lets the main actor's other work take a turn, as
    /// ``LinkTests`` does.
    @Test func everyPageIsDrawnInEveryStateAndEachStateSaysWhatItIs() async throws {
        for kind in PageFixtures.Kind.allCases {
            await Task.yield()
            #expect(PageFixtures.named(kind).map(\.name) == PageFixtures.names(kind))
            // CC-35: the task page's own states come after those every page has, CC-73's after them,
            // and CC-85's last.
            if kind == .task {
                #expect(
                    PageFixtures.names(kind)
                        == PageFixtures.stateNames + PageFixtures.taskStateNames + PageFixtures.completeTaskStateNames
                        + PageFixtures.gateTaskStateNames)
            }
            let loading = try screen(kind, "loading")
            #expect(loading.loading?.isBusy == true && loading.sections.isEmpty && loading.lastRead == "Updating…", "\(kind)")
            let content = try screen(kind, "content")
            #expect(content.loading == nil && content.notice == nil && content.empty == nil && !content.sections.isEmpty, "\(kind)")
            #expect(content.lastRead == "Updated 9\(StudioPresenter.noBreak)s ago", "\(kind)")
            let long = try screen(kind, "long")
            #expect(long.sections.count >= content.sections.count, "\(kind)")
            let empty = try screen(kind, "empty")
            #expect(empty.loading == nil && empty.notice == nil, "\(kind)")
            let notFound = try screen(kind, "not-found")
            #expect(notFound.empty != nil && notFound.sections.isEmpty && notFound.loading == nil, "\(kind)")
            // When the read that found nothing was: not 'Not read yet'.
            #expect(notFound.lastRead == "Read 9\(StudioPresenter.noBreak)s ago", "\(kind)")
            let unreachable = try screen(kind, "unreachable")
            #expect(unreachable.notice?.tone == .warning && unreachable.notice?.button?.label == "Retry", "\(kind)")
            #expect(unreachable.notice?.text.contains("Showing the last good read, from 4\(StudioPresenter.noBreak)min ago.") == true, "\(kind)")
            #expect(unreachable.sections == content.sections, "\(kind): an unreachable page keeps what was read")
            let refused = try screen(kind, "refused")
            #expect(refused.notice?.tone == .danger && refused.notice?.button?.label == "Retry", "\(kind)")
            // The refusal in the words it came in: a shape this app cannot read is not the key's fault.
            #expect(refused.notice?.text.hasPrefix("CC cannot read this page: ") == true, "\(kind)")
            #expect(refused.notice?.text.contains("key") == false, "\(kind): \(refused.notice?.text ?? "")")
            #expect(refused.notice?.text.contains("answered in a shape this app cannot read.") == true, "\(kind)")
            #expect(refused.notice?.text.contains("Showing the last good read, from 4\(StudioPresenter.noBreak)min ago.") == true, "\(kind)")
            #expect(refused.sections == content.sections, "\(kind): a refused page keeps what was read")
            let notPaired = try screen(kind, "not-paired")
            #expect(notPaired.notice?.tone == .danger && notPaired.notice?.button?.label == "Pair again", "\(kind)")
            #expect(notPaired.sections.isEmpty && notPaired.chips.isEmpty && notPaired.loading == nil, "\(kind)")
            // It holds nothing: no time says it shows a read.
            #expect(notPaired.lastRead == nil, "\(kind)")
        }
    }

    @Test func aNotPairedPagesBoardIsNotPairedInTheSidebarAndItsRoomToo() throws {
        for kind in PageFixtures.Kind.allCases {
            let state = PageFixtures.state(kind, "not-paired")
            let screen = StudioPresenter.screen(state, appearance: .system, context: Self.context)
            let board = try #require(PageFixtures.place(kind).board)
            let row = try #require(screen.boards.first { $0.board == board })
            #expect(row.notPaired == "Not paired any more" && row.waiting == nil, "\(kind): \(row)")
            #expect(state.isNotPaired(board), "\(kind)")
        }
    }

    @Test func aTaskOrAPlanNotReadYetSaysItsIdOnceInItsTitle() throws {
        for (kind, eyebrow) in [(PageFixtures.Kind.task, "Task"), (.plan, "Plan")] {
            for name in ["loading", "not-found", "not-paired"] {
                let page = try screen(kind, name)
                #expect(page.eyebrow == eyebrow, "\(kind) \(name)")
                #expect(!page.eyebrow.contains(page.title), "\(kind) \(name): \(page.eyebrow) over \(page.title)")
                #expect(page.voiceOver == "\(eyebrow). \(page.title)", "\(kind) \(name)")
            }
        }
        #expect(try screen(.task, "content").eyebrow == "CC-14 · Task")
    }

    @Test func aPageWhoseBoardNothingReadsSaysSoAndShowsNoneOfItsLastRead() throws {
        let app = StudioFixtures.ccApp
        var state = PageFixtures.state(.task, "content")
        // The core started again, and was handed every board but this one.
        state.coreChanged(.stopped)
        state.coreChanged(.running(version: StudioFixtures.version))
        state.handedOver([StudioFixtures.commitcycle.description])
        state.remove(app.description)
        // The window shows the board's room, which says nothing reads it: a page opened over it says so too.
        state.open(.task(app, "CC-14"))
        if let read = PageFixtures.read(.task(app, "CC-14")) { state.receive(read) }
        #expect(state.isUnheld(app))
        let page = try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
        #expect(page.notice?.text == "CC's core has no key it can use for pow/cc-app, so nothing reads it. Pair it again to read it.")
        #expect(page.notice?.button?.action == .showPairing)
        #expect(page.sections.isEmpty && page.chips.isEmpty && page.loading == nil)
        #expect(page.lastRead == nil)
        // The core would not open the page, as it holds no key for the board, which the poll
        // says as not paired: the page still says nothing reads the board.
        let address = try #require(Place.task(app, "CC-14").page)
        state.receive(
            PageView.Snapshot(
                page: "", board: address.board, place: address.place, state: .notPaired,
                message: "This core holds no key for pow/cc-app."))
        let refused = try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
        #expect(refused.notice == page.notice && refused.lastRead == nil && refused.sections.isEmpty)
    }

    @Test func everyRequestIsShownAPageAtATimeWithPreviousAndNextUnderTheLastPartShown() throws {
        // CC-72: past the core's sixty a page, every request, a page at a time, those waiting
        // on a decision first; nothing says some are not listed.
        let board = StudioFixtures.commitcycle
        let address = try #require(Place.requests(board).page)
        func page(pending: Int, decided: Int, from: Int? = nil, leftOut: Int, waiting: Int? = nil) throws -> PageScreen {
            var state = PageFixtures.state(.requests, "content")
            var rows: [PageView.Request] = []
            for index in 0..<(pending + decided) {
                rows.append(
                    PageView.Request(
                        id: "REQ-\((from ?? 0) + index)", taskId: "CC-\(index)", zoneId: "schema", mode: .write, reason: "It needs it.",
                        requestedBy: "agent", state: index < pending ? .pending : .denied))
            }
            var read = PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: StudioFixtures.iso(-5))
            read.requests = PageView.Rows(rows: rows, leftOut: leftOut, from: from, pending: waiting)
            state.receive(read)
            return try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
        }
        func pagers(_ page: PageScreen) -> [String: [ListPager]] {
            Dictionary(uniqueKeysWithValues: page.sections.map { section in
                (section.id, section.blocks.compactMap { block -> ListPager? in
                    if case .listPager(let pager) = block { return pager }
                    return nil
                })
            })
        }
        func mores(_ page: PageScreen) -> [String] {
            page.sections.flatMap(\.blocks).compactMap { block -> String? in
                if case .more(let text) = block { return text }
                return nil
            }
        }
        // The first page: sixty of the sixty-two waiting, Next under them; each part counts all
        // of its own.
        let first = try page(pending: 60, decided: 0, leftOut: 14, waiting: 62)
        #expect(first.sections.map(\.id) == ["pending"])
        #expect(first.sections.map(\.count) == ["62"])
        let next = ListPager(
            label: "1–60 of 74", voiceOver: "Access requests, requests 1 to 60 of 74", previous: nil, next: .list(.requests(board), page: 1))
        #expect(pagers(first) == ["pending": [next]])
        #expect(next.voiceOver(of: "Next") == "Next page. Access requests, requests 1 to 60 of 74")
        #expect(mores(first).isEmpty)
        // The second: the last two waiting, then the twelve decided, Previous under them.
        let second = try page(pending: 2, decided: 12, from: 60, leftOut: 60, waiting: 62)
        #expect(second.sections.map(\.id) == ["pending", "decided"])
        #expect(second.sections.map(\.count) == ["62", "12"])
        #expect(
            pagers(second) == [
                "pending": [],
                "decided": [
                    ListPager(
                        label: "61–74 of 74", voiceOver: "Access requests, requests 61 to 74 of 74", previous: .list(.requests(board), page: 0),
                        next: nil)
                ],
            ])
        // A page past those waiting shows the decided alone, and counts them all.
        let decided = try page(pending: 0, decided: 60, from: 120, leftOut: 135, waiting: 62)
        #expect(decided.sections.map(\.id) == ["decided"])
        #expect(decided.sections.map(\.count) == ["133"])
        #expect(pagers(decided)["decided"]?.first?.label == "121–180 of 195")
        #expect(pagers(decided)["decided"]?.first?.previous == .list(.requests(board), page: 1))
        #expect(pagers(decided)["decided"]?.first?.next == .list(.requests(board), page: 3))
        // One page holds them all: no pager, and nothing more.
        let all = try page(pending: 2, decided: 3, leftOut: 0)
        #expect(pagers(all) == ["pending": [], "decided": []])
        #expect(mores(all).isEmpty)
    }

    @Test func aPartThatIsProseAloneIsDrawnWithNoCard() throws {
        let page = try screen(.task, "content")
        let prose = page.sections.filter(\.isProse).map(\.id)
        #expect(prose == ["goal", "non-goals"])
        #expect(try screen(.plan, "content").sections.filter(\.isProse).map(\.id).allSatisfy { !$0.hasPrefix("phase") })
    }

    @Test func aTaskPageShowsTheSpecTheChecksTheGrantTheFilesTheNoteAndTheHistory() throws {
        let page = try screen(.task, "content")
        #expect(page.eyebrow == "CC-14 · Task")
        #expect(page.title == "The Studio window: a room for each paired board, read-only")
        #expect(page.voiceOver == "CC-14 · Task. The Studio window: a room for each paired board, read-only")
        #expect(page.chips.map(\.text) == ["In Progress", "High priority", "swiftui", "design-system"])
        // CC-35: the console's order, history last.
        // CC-40: the moves its state allows, after its details.
        #expect(page.sections.map(\.title) == [
            "Details", "Move this task", "Plan", "Pull requests", "Files touched", "Files expected", "Criteria", "Last reply", "Goal",
            "Non-goals", "Grant and zones", "Mentions", "Related tasks", "History",
        ])
        let details = try #require(page.sections.first)
        guard case .facts(let facts) = details.blocks.first else { Issue.record("no facts"); return }
        #expect(facts.first { $0.label == "Plan" } == PageFact(label: "Plan", value: "P-1 #10", place: .plan(StudioFixtures.ccApp, "P-1"), voiceOver: "Plan: P-1 #10. Opens the plan"))
        let criteria = try #require(page.sections.first { $0.id == "criteria" })
        // CC-51: what the last reply said of the third declares it, as the console counts it.
        #expect(criteria.count == "2 of 3 checked · 1 declared")
        guard case .rows(let checks) = criteria.blocks.first else { Issue.record("no criteria"); return }
        #expect(checks.map(\.mark) == [.checked, .checked, .declared])
        #expect(checks[0].lines == ["Checked by owner@example.com · 3\(StudioPresenter.noBreak)h ago", "Hand-in: RenderScreens draws 14 states at both sizes."])
        #expect(checks[2].lines == ["Hand-in: A session test reads every file the app wrote."])
        #expect(checks[2].voiceOver.hasPrefix("Criterion 3 of 3, declared in the hand-in: "))
        let grant = try #require(page.sections.first { $0.id == "grant" })
        guard case .facts(let grantFacts) = grant.blocks.first else { Issue.record("no grant facts"); return }
        #expect(grantFacts.first == PageFact(label: "Grant", value: "2h 40m left"))
        let history = try #require(page.sections.last)
        guard case .rows(let events) = history.blocks.first else { Issue.record("no history"); return }
        #expect(events.first?.title == "mutation · Edit")
        #expect(events.first?.lines == ["app/Sources/CCForMacUI/Studio/StudioView.swift", "agent · 20\(StudioPresenter.noBreak)min ago"])
    }

    @Test func aLongTaskSaysWhatItLeavesOutAndAHandInIsShownByItsHeadings() throws {
        let page = try screen(.task, "long")
        #expect(page.chips.last?.text == "+3")
        // In review: the review is the app's own (CC-40).
        let note = try #require(page.sections.first { $0.id == "note" })
        #expect(note.title == "Hand-in")
        let headings = note.blocks.compactMap { block -> String? in
            if case .subheading(let text) = block { return text }
            return nil
        }
        #expect(headings == ["Done", "Beyond the ask", "Different from the ask", "Verification", "Review against the ask", "Merge danger"])
        #expect(note.blocks.contains(.more("8 more not listed here")))
        let files = try #require(page.sections.first { $0.id == "files" })
        // CC-73: every file, a page at a time: Next asks the core for the page from the 101st.
        #expect(
            files.count == "140"
                && files.blocks.last
                    == .pager(
                        PagePager(
                            label: "1–100 of 140 files", showPrevious: nil,
                            showNext: .showMore(.task(StudioFixtures.ccApp, "CC-14"), .rows(.files, from: 100)))))
        let history = try #require(page.sections.last)
        // The board holds older events: Show earlier events reads the next page (CC-33).
        #expect(history.blocks.last == .button(PageButton(label: "Show earlier events", action: .showMore(.task(StudioFixtures.ccApp, "CC-14"), .history))))
    }

    @Test func anEmptyTaskSaysWhatItHasNot() throws {
        let page = try screen(.task, "empty")
        #expect(page.chips.map(\.text) == ["Triage"])
        let empties = page.sections.flatMap(\.blocks).compactMap { block -> String? in
            if case .empty(let text) = block { return text }
            return nil
        }
        // CC-35: every part in the console's order says it has nothing, the related tasks too.
        #expect(empties == [
            "No pull request linked to CC-14.", "The task has touched no files yet.", "The task named no files it expects to touch.",
            "The task has no criteria yet.", "No hand-in yet.", "The task has no goal written yet.", "The task declared no zones.",
            "No mention waits on CC-14.", "No related task on pow/cc-app.", "Nothing has happened to the task yet.",
        ])
    }

    @Test func notFoundNamesTheTaskOrThePlanOrSaysTheBoardIsNotAtItsAddress() throws {
        #expect(try screen(.task, "not-found").empty?.title == "No task CC-404 on pow/cc-app")
        #expect(try screen(.task, "not-found").title == "CC-404")
        #expect(try screen(.plan, "not-found").empty?.title == "No plan P-404 on pow/cc-app")
        let zones = try screen(.zones, "not-found")
        #expect(zones.empty?.title == "pow/commitcycle is not at its address")
        #expect(zones.empty?.text == "pow/commitcycle: No such board. If the board was renamed, pair it again under its new name.")
    }

    @Test func eachPendingRequestCarriesApproveAndDenyAndOpensItsTask() throws {
        let page = try screen(.requests, "content")
        #expect(page.sections.map(\.title) == ["Waiting on a decision", "Decided"])
        guard case .rows(let pending) = page.sections[0].blocks.first, case .rows(let decided) = page.sections[1].blocks.first else {
            Issue.record("no rows")
            return
        }
        #expect(pending.map(\.title) == ["CC-1431 asks to write in Database schema", "CC-1428 asks to write in Shared contracts"])
        #expect(pending[0].place == .task(StudioFixtures.commitcycle, "CC-1431"))
        // Where the app can decide, Approve and Deny each propose their one write (CC-29), and
        // each row opens its task.
        #expect(pending.allSatisfy { $0.place != nil })
        #expect(pending[0].decisions.map(\.text) == ["Approve", "Deny"])
        #expect(pending[0].decisions.map(\.write) == [WriteFixtures.approve, WriteFixtures.deny])
        #expect(
            pending[0].decisions[0].voiceOver
                == "Approve REQ-88. Opens a sheet to confirm it with Touch ID or your Mac's password first")
        #expect(pending[0].lines.contains("Reason: The drawer reads the zone's risk from a new column."))
        #expect(decided.allSatisfy { $0.decisions.isEmpty })
        #expect(decided.map(\.chip?.text) == ["Approved", "Denied"])
        #expect(decided[0].lines.last == "Approved by owner@example.com · 5\(StudioPresenter.noBreak)h ago")
        #expect(try screen(.requests, "empty").empty?.title == "No access requests")
    }

    /// On a board that refused a decision from this Mac, a team board, its words stand over
    /// the pending requests, and how to decide them: signed in as the zone's owner, from CC's
    /// menu. No request carries a console link to decide it any more (CC-37), and none does
    /// while the core is not running, which leaves nothing to send a decision.
    @Test func whereThePairedMacCannotDecideThePageSaysToSignInAndLinksToNoConsole() throws {
        let refused = try #require(StudioPresenter.screen(WriteFixtures.teamBoardRequests(), appearance: .system, context: Self.context).page)
        let blocks = refused.sections[0].blocks
        #expect(blocks.first == .text("pow/commitcycle refused a decision sent from this Mac, in its words: \(WriteFixtures.teamBoardRefusal)"))
        #expect(
            blocks.dropFirst().first
                == .text(
                    "To decide these, sign in as the zone's owner: Sign in… in CC's menu. "
                        + "CC then decides as you, with your own session, each decision behind Touch ID or your Mac's password."))
        guard case .rows(let pending) = blocks.last else {
            Issue.record("no rows")
            return
        }
        #expect(pending.allSatisfy { $0.decisions.isEmpty })
        // The decided ones say nothing of it.
        #expect(refused.sections[1].blocks.allSatisfy { if case .text = $0 { false } else { true } })

        var stopped = PageFixtures.state(.requests, "content")
        stopped.coreChanged(.stopped)
        let page = try #require(StudioPresenter.screen(stopped, appearance: .system, context: Self.context).page)
        guard case .rows(let rows) = page.sections[0].blocks.first else {
            Issue.record("no rows")
            return
        }
        #expect(rows.allSatisfy { $0.decisions.isEmpty })
    }

    /// Signed in as the zone's owner, the same page offers Approve and Deny again, each as
    /// them, and says nothing of the refusal; signed in as somebody outside the board's
    /// organization, it says so and offers neither (CC-37).
    @Test func signedInAsAMemberOfTheBoardsOrganizationThePageDecidesAsThem() throws {
        let page = try #require(StudioPresenter.screen(WriteFixtures.signedInRequests(), appearance: .system, context: Self.context).page)
        let blocks = page.sections[0].blocks
        #expect(blocks.count == 1)
        guard case .rows(let pending) = blocks.first else {
            Issue.record("no rows")
            return
        }
        #expect(pending.allSatisfy { $0.decisions.count == 2 })
        let approve = try #require(pending.first?.decisions.first)
        #expect(approve.write.decider == .person(email: "owner@example.com", ownsOrganization: true))
        #expect(approve.write.params?.action == .accessDecidePerson)
        #expect(approve.write.request?.zoneOwner == "owner@example.com")

        var outsider = WriteFixtures.teamBoardRequests()
        outsider.signedIn = SignedInPerson(
            base: "https://dash.commitcycle.com", email: "pat@example.com",
            memberships: [.init(organization: "acme", isOwner: true)], signedInAt: StudioFixtures.now)
        let other = try #require(StudioPresenter.screen(outsider, appearance: .system, context: Self.context).page)
        #expect(
            other.sections[0].blocks.dropFirst().first
                == .text(
                    "You are signed in as pat@example.com, who is not a member of pow as of that sign-in, so CC cannot decide these as you. "
                        + "Sign in again from Signed in as pat@example.com… in CC's menu if that changed."))
        guard case .rows(let rows) = other.sections[0].blocks.last else {
            Issue.record("no rows")
            return
        }
        #expect(rows.allSatisfy { $0.decisions.isEmpty })
    }

    /// One part a zone since CC-34, with what is live on it and its owner: the rest is in
    /// OwnersPagePresenterTests.
    @Test func theZoneMapShowsEachZonesOwnerPolicyAndPaths() throws {
        let page = try screen(.zones, "content")
        let zones = page.sections.filter { $0.id.hasPrefix("zone-") }
        #expect(zones.map(\.title) == ["Database schema", "Shared contracts", "Enforcement layers", "Brand and design system"])
        guard case .facts(let facts) = zones[0].blocks.first, case .rows(let paths) = zones[0].blocks[2] else {
            Issue.record("no facts or paths in \(zones[0].blocks)")
            return
        }
        #expect(facts.first { $0.label == "Owner" }?.place == .owners(StudioFixtures.commitcycle))
        #expect(facts.first { $0.label == "Address" }?.value == "owner@example.com")
        #expect(facts.first { $0.label == "Policy" }?.value == "Deny — No writes without an approved request, even inside an active task.")
        #expect(paths.first?.code == ["apps/api/migrations/**", "apps/api/src/db/schema/**"] && paths.first?.place == nil)
        #expect(zones[0].chip?.text == "High risk")
        #expect(try screen(.zones, "empty").empty?.title == "No zones agreed yet")
    }

    @Test func thePlansOpenTheirPagesAndAPlansItemsOpenTheirTasks() throws {
        let plans = try screen(.plans, "content")
        guard case .rows(let rows) = plans.sections.first?.blocks.first else {
            Issue.record("no plans")
            return
        }
        #expect(rows.map(\.place) == ["P-3", "P-4", "P-1", "P-2"].map { .plan(StudioFixtures.commitcycle, $0) })
        #expect(rows.map(\.chip?.text) == ["Active", "Draft", "Closed · Achieved", "Closed · Abandoned"])
        #expect(rows[0].lines == ["Phase 2 · The drawer", "2 of 9 items proved · 2 In Progress · 1 In Review"])

        // The plan's page, every part of it, is PlanPageTests' (CC-30).
        let plan = try screen(.plan, "content")
        #expect(plan.eyebrow == "P-1 · Plan" && plan.chips.map(\.text) == ["Active", "Phases enforced"])
        let phase = try #require(plan.sections.first { $0.title == "Phase 2 · The Studio" })
        #expect(phase.chip?.text == "Current")
        guard case .rows(let items) = phase.blocks.first(where: { if case .rows = $0 { true } else { false } }) else {
            Issue.record("no items")
            return
        }
        #expect(items.map(\.eyebrow) == ["P-1#10", "CC-14", "P-1#11", "CC-15", "CC-9", "P-1#12"])
        #expect(items.map(\.isIndented) == [false, true, false, true, true, false])
        #expect(items.filter { $0.place != nil }.map(\.place) == ["CC-14", "CC-15", "CC-9"].map { .task(StudioFixtures.ccApp, $0) })
        #expect(items[4].lines == ["Bound to an earlier text"])
        let empty = try screen(.plan, "empty")
        #expect(empty.sections.map(\.title) == ["Details", "Phases", "Unplanned work", "Changes"])
    }

    @Test func theCoreStoppedOrStartingSaysSoAndKeepsWhatWasRead() throws {
        var state = PageFixtures.state(.task, "content")
        state.coreChanged(.stopped)
        let stopped = try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
        #expect(stopped.notice?.text == "Not updating while the core is stopped. This page is from the last read, 9\(StudioPresenter.noBreak)s ago. Quit CC and open it again to start the core.")
        #expect(!stopped.sections.isEmpty && stopped.lastRead == "Updated 9\(StudioPresenter.noBreak)s ago")
        var loading = PageFixtures.state(.task, "loading")
        loading.coreChanged(.stopped)
        let nothing = try #require(StudioPresenter.screen(loading, appearance: .system, context: Self.context).page)
        #expect(nothing.loading?.text == "Nothing has been read of CC-14 yet." && nothing.loading?.isBusy == false)
        #expect(nothing.notice?.text == "The core stopped before it read this page. Quit CC and open it again to start the core.")
    }

    @Test func aBoardWhoseKeyStoppedWorkingShowsNothingOfItsPagesWhateverThePageSays() throws {
        var state = PageFixtures.state(.task, "content")
        state.receive(BoardView.Snapshot(board: StudioFixtures.ccApp.description, status: .notPaired))
        let page = try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
        #expect(page.notice?.button?.label == "Pair again" && page.sections.isEmpty && page.title == "CC-14")
    }
}
