import CCBoardView
import Foundation
import Testing
@testable import CCStudioModel

/// CC's menu: its words, what VoiceOver reads, and exactly which page each row opens, under
/// a pinned clock, locale and time zone. macOS draws the menu; everything it shows comes
/// from here.
@MainActor
@Suite struct MenuPresenterTests {
    static let base = "https://dash.commitcycle.com"
    let app = BoardName(tenant: "pow", repo: "cc-app")!
    let commitcycle = BoardName(tenant: "pow", repo: "commitcycle")!
    /// 2026-12-12 10:00:00 UTC.
    let now = Date(timeIntervalSince1970: 1_797_069_600)
    let context: StudioContext

    init() {
        context = StudioContext(
            now: now, locale: Locale(identifier: "en_GB"), timeZone: TimeZone(identifier: "UTC")!,
            links: StudioLinks(base: Self.base)!)
    }

    func iso(_ seconds: TimeInterval) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: now.addingTimeInterval(seconds))
    }

    func inProgress(_ id: String, _ title: String) -> BoardView.InProgressTask {
        BoardView.InProgressTask(id: id, title: title, grant: .noGrant)
    }

    func review(_ id: String, _ title: String) -> BoardView.ReviewTask {
        BoardView.ReviewTask(id: id, title: title, updatedAt: iso(-3_600))
    }

    func request(_ id: String) -> BoardView.AccessRequest {
        BoardView.AccessRequest(
            id: id, taskId: "CC-14", zoneId: "release", mode: .write, reason: "CI", alternative: "None", requestedBy: "agent@example.com")
    }

    /// A board read a minute ago: 2 requests, 5 in review, 3 working, as the console's own example.
    func view(_ board: String = "pow/cc-app", status: BoardView.Status = .ok, lastOkAt: TimeInterval? = -60) -> BoardView.Snapshot {
        BoardView.Snapshot(
            board: board, status: status, lastOkAt: lastOkAt.map(iso),
            counts: BoardView.Counts(triage: 1, todo: 4, inProgress: 3, inReview: 5, done: 40, canceled: 2),
            inProgress: BoardView.Rows(rows: [inProgress("CC-14", "The Studio window"), inProgress("CC-15", "The onboarding"), inProgress("CC-6", "The menu")]),
            inReview: BoardView.Rows(rows: [
                review("CC-5", "Pair this Mac with a board"), review("CC-10", "The menu bar mark"), review("CC-11", "Signing"),
                review("CC-12", "Fonts"), review("CC-13", "The board reader"),
            ]),
            requests: BoardView.Rows(rows: [request("REQ-4"), request("REQ-5")]))
    }

    func section(_ view: BoardView.Snapshot?, core: StudioCore = .running(version: "0.4.0"), unheld: Bool = false) -> MenuSection {
        MenuPresenter.section(app, held: view.map { StudioState.Held(view: $0) }, core: core, unheld: unheld, context: context)
    }

    // MARK: - Links

    @Test func everyBoardRequestAndTaskRowOpensExactlyItsConsolePage() throws {
        let shown = section(view())
        #expect(shown.header.text == "pow/cc-app · 7 waiting · 3 working")
        #expect(shown.header.action == .openPage(URL(string: "https://dash.commitcycle.com/board?board=pow/cc-app")!))
        #expect(shown.rows.map(\.text) == [
            "2 access requests · Decide in the console",
            "CC-5 · Pair this Mac with a board · In Review",
            "CC-10 · The menu bar mark · In Review",
            "CC-11 · Signing · In Review",
            "CC-12 · Fonts · In Review",
            "CC-13 · The board reader · In Review",
            "3 more in the console",
        ])
        #expect(shown.rows.map { $0.action.page?.absoluteString } == [
            "https://dash.commitcycle.com/requests?board=pow/cc-app",
            "https://dash.commitcycle.com/board?board=pow/cc-app#CC-5",
            "https://dash.commitcycle.com/board?board=pow/cc-app#CC-10",
            "https://dash.commitcycle.com/board?board=pow/cc-app#CC-11",
            "https://dash.commitcycle.com/board?board=pow/cc-app#CC-12",
            "https://dash.commitcycle.com/board?board=pow/cc-app#CC-13",
            "https://dash.commitcycle.com/board?board=pow/cc-app",
        ])
    }

    @Test func openCCOpensTheStudioAndPairUnpairAndQuitOpenNoConsolePage() {
        var state = StudioState(core: .running(version: "0.4.0"))
        state.pair([app, commitcycle])
        state.receive(view())
        let menu = MenuPresenter.screen(state, keyed: [commitcycle, app], context: context)
        #expect(menu.openStudio == MenuRow(text: "Open CC", voiceOver: "Open CC", action: .openStudio))
        #expect(menu.pairBoard == MenuRow(text: "Pair a board…", voiceOver: "Pair a board", action: .showPairing))
        #expect(menu.unpairTitle == "Unpair")
        #expect(menu.unpair == [
            MenuRow(text: "pow/cc-app…", voiceOver: "Unpair pow/cc-app", action: .unpair(app)),
            MenuRow(text: "pow/commitcycle…", voiceOver: "Unpair pow/commitcycle", action: .unpair(commitcycle)),
        ])
        #expect(menu.quit == MenuRow(text: "Quit CC", voiceOver: "Quit CC", action: .quit))
        for row in [menu.openStudio, menu.pairBoard, menu.quit] + menu.unpair {
            #expect(row.action.page == nil, "\(row.text) opens a console page")
        }
        // Every row that opens a page opens one of the console, on the board of its section.
        for section in menu.sections {
            for row in [section.header] + section.rows {
                let page = row.action.page
                #expect(page != nil, "\(row.text) opens no page")
                #expect(page?.absoluteString.hasPrefix("https://dash.commitcycle.com/") == true)
                #expect(page?.query == "board=\(section.board.description)")
            }
        }
        // A section per board the Studio lists, in its order, each opening its own board: the
        // name alone until the board has been read.
        #expect(menu.sections.map(\.header.text) == ["pow/cc-app · 7 waiting · 3 working", "pow/commitcycle"])
        #expect(menu.sections.last?.header.action == .openPage(URL(string: "https://dash.commitcycle.com/board?board=pow/commitcycle")!))
        #expect(menu.empty == nil)
    }

    @Test func withNoBoardPairedTheMenuSaysSo() {
        let menu = MenuPresenter.screen(StudioState(core: .running(version: "0.4.0")), keyed: [], context: context)
        #expect(menu.sections.isEmpty)
        #expect(menu.empty == "No board is paired with this Mac")
        #expect(menu.unpair.isEmpty)
    }

    // MARK: - N waiting · M working

    @Test func theBoardRowSaysNWaitingMWorkingAndThePartsLineUnderItWhatTheyAreMadeOf() {
        // N: the pending requests and the tasks In Review. M: the tasks In Progress.
        #expect(section(view()).header.text == "pow/cc-app · 7 waiting · 3 working")
        #expect(section(view()).parts == "2 requests · 5 in review · 3 working")
        var many = view()
        many.requests?.leftOut = 18
        many.counts?.inReview = 34
        many.counts?.inProgress = 1_470
        #expect(section(many).header.text == "pow/cc-app · 54 waiting · 1,470 working")
        // Kept while the board cannot be reached, with the time of the last good read.
        #expect(section(view(status: .unreachable)).header.text == "pow/cc-app · 7 waiting · 3 working")
        // The name alone while the counts are not known: loading, or not paired any more.
        #expect(section(nil).header.text == "pow/cc-app")
        #expect(section(view(status: .notPaired)).header.text == "pow/cc-app")
    }

    @Test func aSectionShowsItsPartsAndLeavesOutThoseAtZero() {
        #expect(section(view()).parts == "2 requests · 5 in review · 3 working")
        #expect(MenuPresenter.parts(requests: 1, review: 0, working: 3, context: context) == "1 request · 3 working")
        #expect(MenuPresenter.parts(requests: 0, review: 5, working: 0, context: context) == "5 in review")
        #expect(MenuPresenter.parts(requests: 0, review: 0, working: 1_470, context: context) == "1,470 working")
        #expect(MenuPresenter.parts(requests: 0, review: 0, working: 0, context: context) == "Nothing waiting or working")
        // The counts, not the rows the view lists: requests come from their list's total.
        var many = view()
        many.requests?.leftOut = 18
        many.counts?.inReview = 34
        #expect(section(many).parts == "20 requests · 34 in review · 3 working")
    }

    @Test func voiceOverReadsABoardAsNWaitingMWorkingAndATaskAsItsIdTitleAndState() {
        let shown = section(view())
        #expect(shown.header.voiceOver == "pow/cc-app, 7 waiting, 3 working")
        #expect(shown.rows[0].voiceOver == "2 access requests. Decide in the console")
        #expect(shown.rows[1].voiceOver == "CC-5, Pair this Mac with a board, In Review")
        #expect(shown.rows.last?.voiceOver == "3 more tasks, in the console")
        let task = MenuPresenter.taskRow(id: "CC-14", title: "The Studio window", state: "In Progress", board: app, context: context)
        #expect(task.voiceOver == "CC-14, The Studio window, In Progress")
        #expect(task.text == "CC-14 · The Studio window · In Progress")
    }

    @Test func aSectionShowsAtMostFiveTasksInReviewFirstThenTheRestInTheConsole() {
        var few = view()
        few.inReview = BoardView.Rows(rows: [review("CC-5", "Pair this Mac with a board")])
        few.counts?.inReview = 1
        let shown = section(few)
        #expect(shown.rows.map(\.text) == [
            "2 access requests · Decide in the console",
            "CC-5 · Pair this Mac with a board · In Review",
            "CC-14 · The Studio window · In Progress",
            "CC-15 · The onboarding · In Progress",
            "CC-6 · The menu · In Progress",
        ])
        // The tasks the view left out count too.
        var capped = view()
        capped.inProgress?.leftOut = 1_470
        capped.counts?.inProgress = 1_473
        #expect(section(capped).rows.last?.text == "1,473 more in the console")
        #expect(section(capped).rows.filter { $0.text.contains(" · In ") }.count == MenuPresenter.tasksPerBoard)
        // Nothing waits and nothing is under way: no rows.
        var quiet = view()
        quiet.requests = BoardView.Rows(rows: [])
        quiet.inReview = BoardView.Rows(rows: [])
        quiet.inProgress = BoardView.Rows(rows: [])
        quiet.counts = BoardView.Counts(triage: 0, todo: 2, inProgress: 0, inReview: 0, done: 9, canceled: 0)
        #expect(section(quiet).rows.isEmpty)
        #expect(section(quiet).parts == "Nothing waiting or working")
        #expect(section(quiet).header.text == "pow/cc-app · 0 waiting · 0 working")
        #expect(section(quiet).header.voiceOver == "pow/cc-app, 0 waiting, 0 working")
    }

    @Test func aLongTitleIsCutSoTheMenuStaysNarrow() {
        let long = String(repeating: "word ", count: 30)
        let row = MenuPresenter.taskRow(id: "CC-9", title: long, state: "In Review", board: app, context: context)
        let shown = row.text.dropFirst("CC-9 · ".count).dropLast(" · In Review".count)
        #expect(shown.count == MenuPresenter.titleLength)
        #expect(shown.hasSuffix("…"))
        // VoiceOver reads it whole.
        #expect(row.voiceOver == "CC-9, \(long), In Review")
    }

    // MARK: - States

    @Test func whileLoadingASectionSaysItReadsTheBoardForTheFirstTime() {
        let loading = section(nil)
        #expect(loading.header.voiceOver == "pow/cc-app, not read yet")
        #expect(loading.parts == nil)
        #expect(loading.status == "Reading for the first time…")
        #expect(loading.rows.isEmpty)
        #expect(loading.header.action.page?.absoluteString == "https://dash.commitcycle.com/board?board=pow/cc-app")
        var updating = view(status: .updating, lastOkAt: nil)
        updating.counts = nil
        updating.inProgress = nil
        updating.inReview = nil
        updating.requests = nil
        #expect(section(updating).status == "Reading for the first time…")
        #expect(section(nil, core: .starting).status == "Starting the core…")
        #expect(section(view(), core: .running(version: "0.4.0")).status == nil)
    }

    @Test func aBoardThatCannotBeReachedKeepsItsLastCountsWithTheTimeOfTheLastGoodRead() {
        let down = section(view(status: .unreachable, lastOkAt: -95))
        #expect(down.status == "Cannot be reached · last good read at 09:58")
        #expect(down.parts == "2 requests · 5 in review · 3 working")
        #expect(down.rows.count == 7)
        #expect(down.header.voiceOver == "pow/cc-app, 7 waiting, 3 working, Cannot be reached · last good read at 09:58")
        // Read on another day, the day too.
        let yesterday = section(view(status: .unreachable, lastOkAt: -20 * 3_600))
        #expect(yesterday.status?.hasPrefix("Cannot be reached · last good read at 11 Dec 2026") == true, "\(yesterday.status ?? "")")
        #expect(yesterday.status?.hasSuffix("14:00") == true)
        // It recovers on its own: the next view that reads says nothing more.
        #expect(section(view()).status == nil)
    }

    @Test func aBoardWhoseKeyStoppedWorkingSaysItIsNotPairedAnyMoreWithNoCounts() {
        let gone = section(view(status: .notPaired))
        #expect(gone.status == "Not paired any more · pair it again to read it")
        #expect(gone.parts == nil)
        #expect(gone.rows.isEmpty)
        #expect(gone.header.voiceOver == "pow/cc-app, not paired any more")
        #expect(gone.header.action.page?.absoluteString == "https://dash.commitcycle.com/board?board=pow/cc-app")
    }

    @Test func aBoardWhoseKeyStoppedWorkingStaysNotPairedWithNoCountsWhileTheCoreStartsAgain() {
        var state = StudioState(core: .running(version: "0.4.0"))
        state.pair([app])
        state.receive(view())
        state.receive(view(status: .notPaired))
        func shown() -> MenuSection { MenuPresenter.screen(state, keyed: [app], context: context).sections[0] }
        let gone = shown()
        #expect(gone.status == "Not paired any more · pair it again to read it")
        #expect(gone.parts == nil && gone.rows.isEmpty && gone.header.text == "pow/cc-app")
        // The core starts again: its rows are from before the key stopped working.
        state.coreChanged(.starting)
        #expect(shown() == gone)
        // The new core answers, and its first view of the board knows nothing yet.
        state.coreChanged(.running(version: "0.4.0"))
        var unchecked = view(status: .unchecked, lastOkAt: nil)
        unchecked.counts = nil
        unchecked.inProgress = nil
        unchecked.inReview = nil
        unchecked.requests = nil
        state.receive(unchecked)
        #expect(shown() == gone)
        // Nor while it reads, nor when the board refuses the key again.
        var updating = unchecked
        updating.status = .updating
        state.receive(updating)
        #expect(shown() == gone)
        state.receive(view(status: .notPaired))
        #expect(shown() == gone)
        // A read with a key works, as after pairing it again: the counts are back.
        state.receive(view())
        #expect(shown().parts == "2 requests · 5 in review · 3 working")
        #expect(shown().status == nil)
        #expect(shown().header.text == "pow/cc-app · 7 waiting · 3 working")
    }

    @Test func everyOtherStateSaysWhyInAFewWordsAndKeepsTheCounts() {
        #expect(section(view(status: .wrongBoard)).status == "Not a board at this address · last good read at 09:59")
        #expect(section(view(status: .tooOld)).status == "Needs a newer CC · last good read at 09:59")
        #expect(section(view(status: .rejected)).status == "Refused this Mac's read · last good read at 09:59")
        #expect(
            section(view(status: .outsidePerimeter)).status
                == "Something stands between this Mac and the board · last good read at 09:59")
        var paused = view(status: .paused)
        paused.until = iso(90)
        #expect(section(paused).status == "Asked this Mac to slow down · reads again at 10:01 · last good read at 09:59")
        #expect(section(view(), core: .stopped).status == "The core stopped · last good read at 09:59")
        #expect(section(view(), core: .starting).status == "Not updating while the core starts · last good read at 09:59")
        #expect(section(nil, unheld: true).status == "No key CC can use · pair it again to read it")
        for status in [BoardView.Status.wrongBoard, .tooOld, .rejected, .outsidePerimeter, .paused] {
            #expect(section(view(status: status)).parts == "2 requests · 5 in review · 3 working")
        }
    }

    // MARK: - One state

    @Test func theMenuReadsTheStudiosOneStateAndHearsEachChange() {
        let model = StudioModel(
            links: StudioLinks(base: Self.base)!, appearance: AppearanceStore(holding: .system), actions: .none,
            clock: { [now] in now }, locale: Locale(identifier: "en_GB"), timeZone: TimeZone(identifier: "UTC")!)
        var heard = 0
        model.observe { heard += 1 }
        model.coreChanged(.running(version: "0.4.0"))
        model.paired([app])
        #expect(model.menu(keyed: [app]).sections.first?.status == "Reading for the first time…")
        model.received(view())
        #expect(model.menu(keyed: [app]).sections.first?.parts == "2 requests · 5 in review · 3 working")
        model.received(view(status: .unreachable))
        #expect(model.menu(keyed: [app]).sections.first?.parts == "2 requests · 5 in review · 3 working")
        #expect(heard == 4)
        // The window's own hook still hears every change too.
        var window = 0
        model.onChange = { window += 1 }
        model.received(view(status: .notPaired))
        #expect(window == 1 && heard == 5)
        #expect(model.menu(keyed: [app]).sections.first?.status == "Not paired any more · pair it again to read it")
    }
}
