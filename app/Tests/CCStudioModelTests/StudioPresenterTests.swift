import CCBoardView
import Foundation
import Testing
@testable import CCStudioModel

/// The no-break space between a number and its unit in the Studio's times.
private let nb = "\u{00A0}"

/// The Studio's words, links and VoiceOver labels, under a pinned clock, locale and time zone.
@Suite struct StudioPresenterTests {
    static let base = "https://dash.commitcycle.com"
    let board = BoardName(tenant: "pow", repo: "cc-app")!
    /// 2026-12-12 10:00:00 UTC.
    let now = Date(timeIntervalSince1970: 1_797_069_600)
    let context: StudioContext

    init() {
        context = StudioContext(
            now: now, locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!,
            links: StudioLinks(base: Self.base)!)
    }

    /// An ISO 8601 time, `seconds` from the pinned clock.
    func iso(_ seconds: TimeInterval) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: now.addingTimeInterval(seconds))
    }

    /// A board read a minute ago, with a task of each kind and a request and a zone.
    func view(status: BoardView.Status = .ok, message: String? = nil, until: String? = nil) -> BoardView.Snapshot {
        BoardView.Snapshot(
            board: "pow/cc-app", status: status, message: message, until: until, lastOkAt: iso(-60),
            counts: BoardView.Counts(triage: 3, todo: 12, inProgress: 2, inReview: 1, done: 40, canceled: 7),
            inProgress: BoardView.Rows(rows: [
                BoardView.InProgressTask(
                    id: "CC-14", title: "The Studio window", planId: "P-1", planItem: "10",
                    grant: .granted(expires: iso(5 * 3600), zones: BoardView.Rows(rows: [BoardView.GrantZone(id: "release", mode: .write, expires: iso(3 * 3600 + 12 * 60))]))),
                BoardView.InProgressTask(id: "CC-15", title: "The onboarding", grant: .noGrant),
            ]),
            inReview: BoardView.Rows(rows: [BoardView.ReviewTask(id: "CC-5", title: "Pair this Mac with a board", updatedAt: iso(-2 * 3600))]),
            requests: BoardView.Rows(rows: [
                BoardView.AccessRequest(
                    id: "REQ-4", taskId: "CC-14", zoneId: "release", mode: .write, reason: "CI", alternative: "None",
                    requestedBy: "agent@example.com")
            ], leftOut: 1),
            zones: BoardView.Rows(rows: [
                BoardView.Zone(id: "release", name: "Release", risk: .high, owner: "owner@example.com", defaultPolicy: .deny, pathCount: 2)
            ], leftOut: 3))
    }

    func room(_ view: BoardView.Snapshot, isStale: Bool = false, core: StudioCore = .running(version: "0.4.0")) -> Room {
        StudioPresenter.room(board, held: StudioState.Held(view: view, isStale: isStale), core: core, context: context)
    }

    // MARK: - Links

    @Test func everyRowOpensItsPageInTheAppAndNewTaskItsForm() throws {
        let shown = room(view())
        let inProgress = try #require(shown.inProgress)
        let waiting = try #require(shown.waiting)

        #expect(inProgress.rows.map(\.place) == [.task(board, "CC-14"), .task(board, "CC-15")])
        #expect(waiting.requests?.place == .requests(board))
        #expect(waiting.requests?.text == "2 access requests")
        #expect(waiting.review.map(\.place) == [.task(board, "CC-5")])
        #expect(shown.zones?.place == .zones(board))
        // New task is the app's own form (CC-38): it opens no place, and sends nothing itself.
        #expect(shown.newTask?.action == .compose(.newTask(board)))
        #expect(shown.newTask?.text == "New task…")
        #expect(shown.newTask?.voiceOver == "New task on pow/cc-app. Files it in Triage, after Touch ID or your Mac's password")
        // While nothing could send it, it is not there: the core stopped, or the key stopped working.
        #expect(room(view(), core: .stopped).newTask == nil)
        // The counts are read, not pressed.
        #expect(shown.counts?.voiceOver == "Triage 3, Todo 12, In Progress 2, In Review 1, Done 40")

        // A capped list ends with 'Show 30 more', which lists more in place.
        var capped = view()
        capped.inProgress?.leftOut = 1_470
        capped.inReview?.leftOut = 34
        let more = self.room(capped)
        #expect(more.inProgress?.more == MoreRow(
            text: "Show 30 more", voiceOver: "Show 30 more In Progress, of 1,470 not shown", board: board,
            list: .inProgress, canShowMore: true))
        #expect(more.waiting?.more?.text == "Show 30 more")
        var few = view()
        few.inReview?.leftOut = 4
        #expect(self.room(few).waiting?.more?.text == "Show 4 more")
        #expect(self.room(view()).inProgress?.more == nil)
        // At the most a room lists, the row only says how many it leaves out.
        let most = StudioPresenter.room(
            board, held: StudioState.Held(view: capped), core: .running(version: "0.4.0"),
            rows: BoardView.ListRows(inProgress: StudioState.rowsAtMost), context: context)
        #expect(most.inProgress?.more == MoreRow(
            text: "1,470 more not listed here", voiceOver: "1,470 more In Progress, not listed here", board: board,
            list: .inProgress, canShowMore: false))
        // Each list on its own: In Review, asked for nothing more, still offers more.
        #expect(most.waiting?.more?.canShowMore == true)
        #expect(most.waiting?.more?.list == .inReview)
    }

    @Test func showMoreAsksForThirtyRowsMoreOfItsOwnListOnlyUpToTheMost() {
        var state = StudioState(paired: [board])
        #expect(state.rows(of: board, .inProgress) == 30)
        #expect(state.rows(of: board, .inReview) == 30)
        state.showMore(.inProgress, of: board)
        #expect(state.rows(of: board, .inProgress) == 60)
        // The other list stays at its 30.
        #expect(state.rows(of: board, .inReview) == 30)
        #expect(state.rows[board] == BoardView.ListRows(inProgress: 60))
        state.showMore(.inReview, of: board)
        #expect(state.rows[board] == BoardView.ListRows(inProgress: 60, inReview: 60))
        for _ in 0..<10 { state.showMore(.inProgress, of: board) }
        #expect(state.rows(of: board, .inProgress) == StudioState.rowsAtMost)
        #expect(state.rows(of: board, .inReview) == 60)
    }

    /// The service's address names its host, and makes no URL: the app opens no console page (CC-41).
    @Test func theServicesAddressNamesItsHost() {
        let links = StudioLinks(base: Self.base)!
        #expect(links.host == "dash.commitcycle.com")
        #expect(StudioLinks(base: "dash.commitcycle.com") == nil)
        #expect(StudioLinks(base: "ftp://dash.commitcycle.com") == nil)
    }

    @Test func theNoticesButtonsReadAgainOrOpenThePairingWindow() {
        let unreachable = room(view(status: .unreachable, message: "Could not reach dash.commitcycle.com."))
        #expect(unreachable.notice?.button == NoticeButton(label: "Retry", action: .readAgain(board)))
        #expect(
            unreachable.notice?.text
                == "Could not reach dash.commitcycle.com. Showing the last good read, from 1\(nb)min ago.")
        let notPaired = room(view(status: .notPaired, message: "pow/cc-app no longer accepts this Mac's key."))
        #expect(notPaired.notice?.button == NoticeButton(label: "Pair again", action: .showPairing))
        #expect(notPaired.notice?.tone == .danger)
        for status in [BoardView.Status.paused, .wrongBoard, .tooOld, .outsidePerimeter, .rejected] {
            #expect(room(view(status: status)).notice?.button == nil, "\(status)")
        }
        for status in [BoardView.Status.ok, .updating, .unchecked] {
            #expect(room(view(status: status)).notice == nil, "\(status)")
        }
    }

    // MARK: - Grants

    @Test func theGrantUsesTheEarliestOfItsExpiryAndItsZones() {
        func grant(_ expires: TimeInterval?, zones: [TimeInterval?]) -> String {
            let rows = zones.enumerated().map { BoardView.GrantZone(id: "z\($0.offset)", mode: .write, expires: $0.element.map(iso)) }
            return StudioPresenter.grant(.granted(expires: expires.map(iso), zones: BoardView.Rows(rows: rows)), now: now).text
        }
        #expect(grant(5 * 3600, zones: [3 * 3600 + 12 * 60]) == "Grant · 3h 12m left")
        #expect(grant(3 * 3600 + 12 * 60, zones: [5 * 3600]) == "Grant · 3h 12m left")
        #expect(grant(nil, zones: [12 * 60 + 30, 40 * 60]) == "Grant · 12m left")
        #expect(grant(26 * 3600 + 59 * 60, zones: [nil]) == "Grant · 26h left")
        #expect(grant(5 * 3600, zones: [-30]) == "Grant expired")
        #expect(grant(30, zones: []) == "Grant · under a minute left")
        #expect(StudioPresenter.grant(.noGrant, now: now).text == "No grant")
        #expect(StudioPresenter.grant(.unread, now: now).text == "Grant not read yet")
        #expect(StudioPresenter.grant(.granted(expires: nil, zones: BoardView.Rows(rows: [])), now: now).text == "Grant · no expiry")
    }

    @Test func theGrantNeverShowsZeroOrANegativeTime() {
        let edges: [(TimeInterval, String)] = [
            (-3600, "Grant expired"), (-1, "Grant expired"), (0, "Grant expired"), (0.5, "Grant · under a minute left"),
            (59.9, "Grant · under a minute left"), (60, "Grant · 1m left"), (3599, "Grant · 59m left"),
            (3600, "Grant · 1h left"), (3660, "Grant · 1h 1m left"), (86_399, "Grant · 23h 59m left"),
            (86_400, "Grant · 24h left"),
        ]
        for (seconds, text) in edges {
            let grant = BoardView.Grant.granted(expires: iso(seconds), zones: BoardView.Rows(rows: []))
            #expect(StudioPresenter.grant(grant, now: now).text == text, "\(seconds) s")
        }
        // Every 37 seconds from two minutes past to two hours ahead, then every 20 minutes and
        // 37 seconds to thirty hours ahead: no 0 and no minus. Coarser past two hours, so that
        // the sweep keeps off the cores the timing tests beside it run on.
        var seconds: TimeInterval = -120
        while seconds < 30 * 3600 {
            let grant = BoardView.Grant.granted(expires: iso(seconds), zones: BoardView.Rows(rows: []))
            let text = StudioPresenter.grant(grant, now: now).text
            #expect(!text.contains("-") && text.range(of: #"(^|\D)0[hm]"#, options: .regularExpression) == nil, "\(seconds) s: \(text)")
            seconds += seconds < 2 * 3600 ? 37 : 1237
        }
    }

    // MARK: - Times

    @Test func relativeTimesReadFrom12SecondsAgoTo3HoursAgo() {
        func lastRead(_ seconds: TimeInterval, status: BoardView.Status = .ok) -> String {
            var view = view(status: status)
            view.lastOkAt = iso(-seconds)
            return StudioPresenter.lastRead(view, core: .running(version: "0.4.0"), context: context)
        }
        #expect(lastRead(12) == "Updated 12\(nb)s ago")
        #expect(lastRead(0) == "Updated 1\(nb)s ago")
        #expect(lastRead(59) == "Updated 59\(nb)s ago")
        #expect(lastRead(60) == "Updated 1\(nb)min ago")
        #expect(lastRead(4 * 60 + 30) == "Updated 4\(nb)min ago")
        #expect(lastRead(3599) == "Updated 59\(nb)min ago")
        #expect(lastRead(3600) == "Updated 1\(nb)h ago")
        #expect(lastRead(3 * 3600 + 59 * 60) == "Updated 3\(nb)h ago")
        // From 48 hours, days, as the design system's relativeTime has it.
        #expect(lastRead(47 * 3600 + 59 * 60) == "Updated 47\(nb)h ago")
        #expect(lastRead(48 * 3600) == "Updated 2\(nb)days ago")
        #expect(lastRead(50 * 3600) == "Updated 2\(nb)days ago")
        #expect(lastRead(9 * 24 * 3600) == "Updated 9\(nb)days ago")
        #expect(lastRead(365 * 24 * 3600) == "Updated 365\(nb)days ago")
        #expect(lastRead(12, status: .updating) == "Updating…")
        // A read under way shows only while a core runs.
        var updating = view(status: .updating)
        updating.lastOkAt = iso(-12)
        #expect(StudioPresenter.lastRead(updating, core: .stopped, context: context) == "Updated 12\(nb)s ago")
        #expect(StudioPresenter.lastRead(nil, core: .starting, context: context) == "Not read yet")
    }

    @Test func pausedSaysWhenTheBoardIsReadAgainInTheLocaleAndTimeZone() {
        let paused = view(status: .paused, message: "pow/cc-app is rate limited; reading it again in 60 s.", until: iso(90))
        let london = StudioContext(
            now: now, locale: Locale(identifier: "en_GB"), timeZone: TimeZone(identifier: "Asia/Tokyo")!,
            links: StudioLinks(base: Self.base)!)
        let notice = StudioPresenter.notice(board, held: StudioState.Held(view: paused), core: .running(version: "0.4.0"), context: london)
        // 10:01:30 UTC is 19:01 in Tokyo.
        #expect(notice?.text == "pow/cc-app asked this Mac to slow down. CC reads it again at 19:01.")
        #expect(notice?.tone == .info)
        // Once that time has passed, shortly.
        let late = view(status: .paused, until: iso(-5))
        #expect(room(late).notice?.text == "pow/cc-app asked this Mac to slow down. CC reads it again shortly.")
    }

    // MARK: - VoiceOver

    @Test func voiceOverReadsABoardRowAndATaskRow() throws {
        let row = StudioPresenter.boardRow(board, view: view(), isSelected: true, context: context)
        // Two requests and one task In Review wait; two tasks are In Progress.
        #expect(row.voiceOver == "pow/cc-app, 3 waiting, 2 working")
        #expect(row.text == "pow/cc-app")
        #expect(row.waiting == "3 waiting")
        let task = try #require(room(view()).inProgress?.rows.first)
        #expect(task.voiceOver == "CC-14, The Studio window, In Progress, Grant · 3h 12m left")
        #expect(task.plan == "P-1 #10")
        #expect(task.detail == "Grant · 3h 12m left")
        let none = try #require(room(view()).inProgress?.rows.last)
        #expect(none.voiceOver == "CC-15, The onboarding, In Progress, No grant")
        #expect(none.plan == nil)
        // An In Review row reads what it shows: its last update, as its fourth part.
        #expect(room(view()).waiting?.review.first?.voiceOver == "CC-5, Pair this Mac with a board, In Review, Updated 2\(nb)h ago")
        #expect(room(view()).waiting?.review.first?.detail == "Updated 2\(nb)h ago")
    }

    @Test func countsComeFromTheBoardsCountsAndNotFromTheRowsItSent() throws {
        // A board with more tasks than the view carries: 30 rows of 128 In Progress, 30 of
        // 64 In Review, and one access request.
        var capped = view()
        capped.counts = BoardView.Counts(triage: 61, todo: 402, inProgress: 128, inReview: 64, done: 845, canceled: 23)
        capped.inProgress = BoardView.Rows(
            rows: (0..<30).map { BoardView.InProgressTask(id: "CC-\(1_400 + $0)", title: "Task \($0)", grant: .noGrant) }, leftOut: 98)
        capped.inReview = BoardView.Rows(
            rows: (0..<30).map { BoardView.ReviewTask(id: "CC-\(1_300 + $0)", title: "Review \($0)", updatedAt: iso(Double(-($0 + 1) * 1_500))) },
            leftOut: 34)
        capped.requests = BoardView.Rows(rows: [try #require(view().requests?.rows.first)])

        let row = StudioPresenter.boardRow(board, view: capped, isSelected: true, context: context)
        #expect(row.voiceOver == "pow/cc-app, 65 waiting, 128 working")
        #expect(row.waiting == "65 waiting")
        let shown = room(capped)
        #expect(shown.counts?.counts.map(\.value) == ["61", "402", "128", "64", "845"])
        let working = try #require(shown.inProgress)
        #expect(working.count == "128")
        #expect(working.rows.count == 30)
        #expect(working.more?.text == "Show 30 more")
        let waiting = try #require(shown.waiting)
        #expect(waiting.count == "65")
        #expect(waiting.requests?.text == "1 access request")
        #expect(waiting.review.count == 30)
        #expect(waiting.review.first?.detail == "Updated 25\(nb)min ago")
        #expect(waiting.review.first?.voiceOver == "CC-1300, Review 0, In Review, Updated 25\(nb)min ago")
        #expect(waiting.more?.text == "Show 30 more")
        #expect(waiting.empty == nil)

        // Only requests wait: the list says nothing of an empty review.
        var onlyRequests = view()
        onlyRequests.inReview = BoardView.Rows(rows: [])
        onlyRequests.counts?.inReview = 0
        let requests = try #require(room(onlyRequests).waiting)
        #expect(requests.count == "2")
        #expect(requests.review.isEmpty)
        #expect(requests.empty == nil)
    }

    @Test func nothingWaitingLeavesTheBadgeOutAndANewBoardIsNotReadYet() {
        var quiet = view()
        quiet.requests = BoardView.Rows(rows: [])
        quiet.inReview = BoardView.Rows(rows: [])
        quiet.counts?.inReview = 0
        let row = StudioPresenter.boardRow(board, view: quiet, isSelected: false, context: context)
        #expect(row.waiting == nil)
        #expect(row.voiceOver == "pow/cc-app, 0 waiting, 2 working")
        let unread = StudioPresenter.boardRow(board, view: nil, isSelected: false, context: context)
        #expect(unread.waiting == nil && unread.voiceOver == "pow/cc-app, not read yet")
    }

    // MARK: - The room

    @Test func theRoomCountsFiveStatesAndSaysWhatWaitsAndItsZones() throws {
        let shown = room(view())
        let counts = try #require(shown.counts)
        #expect(counts.counts.map(\.label) == ["Triage", "Todo", "In Progress", "In Review", "Done"])
        #expect(counts.counts.map(\.value) == ["3", "12", "2", "1", "40"])
        #expect(!counts.voiceOver.contains("Canceled"))
        #expect(shown.waiting?.requests?.text == "2 access requests")
        #expect(shown.waiting?.count == "3")
        #expect(shown.zones?.text == "4 zones · Zone map")
        #expect(shown.lastRead == "Updated 1\(nb)min ago")
        #expect(shown.title == "pow/cc-app")

        // As pow/cc-app is: no zones and no requests.
        var bare = view()
        bare.zones = BoardView.Rows(rows: [])
        bare.requests = BoardView.Rows(rows: [])
        let empty = self.room(bare)
        #expect(empty.zones?.text == "No zones agreed yet")
        #expect(empty.zones?.place == .zones(board))
        #expect(empty.waiting?.requests == nil)
        bare.inReview = BoardView.Rows(rows: [])
        bare.counts?.inReview = 0
        #expect(self.room(bare).waiting?.empty == "Nothing waits on the board: no access requests, and no task In Review.")
        let one = BoardView.Rows(rows: [BoardView.Zone(id: "z", name: "Z", risk: .low, owner: "o", defaultPolicy: .open, pathCount: 1)])
        bare.zones = one
        #expect(self.room(bare).zones?.text == "1 zone · Zone map")
    }

    @Test func eachStatusAddsOneLineAndKeepsTheLastGoodRows() {
        // What happened, that the rows are the last good read, and what to do now.
        let last = "Showing the last good read, from 1\(nb)min ago."
        let lines: [(BoardView.Status, String?, String)] = [
            (.unreachable, nil, "pow/cc-app did not answer. Showing the last good read, from 1\(nb)min ago."),
            (.notPaired, nil, "This Mac's key no longer works on pow/cc-app: the board stopped accepting it. Pair it again to read it."),
            (
                .wrongBoard, "pow/cc-app: No such board.",
                "pow/cc-app: No such board. \(last) If the board was renamed, pair it again under its new name."
            ),
            (
                .wrongBoard, nil,
                "pow/cc-app is not a board at this address. \(last) If the board was renamed, pair it again under its new name."
            ),
            (.tooOld, nil, "pow/cc-app no longer speaks this app's protocol. \(last) Install a newer CC to read it again."),
            (.tooOld, "Update the app", "Update the app. \(last) Install a newer CC to read it again."),
            (
                .outsidePerimeter, "dash.commitcycle.com answered with a web page, not the board's API.",
                "dash.commitcycle.com answered with a web page, not the board's API. \(last) CC keeps trying."
            ),
            (.outsidePerimeter, nil, "Something stands between this Mac and pow/cc-app, such as a sign-in page. \(last) CC keeps trying."),
            (.rejected, nil, "pow/cc-app refused this Mac's read. \(last) CC keeps trying."),
            (
                .rejected, "pow/cc-app answered tasks in a shape this app cannot read.",
                "pow/cc-app answered tasks in a shape this app cannot read. \(last) CC keeps trying."
            ),
        ]
        for (status, message, text) in lines {
            let shown = room(view(status: status, message: message))
            #expect(shown.notice?.text == text, "\(status)")
            // The rows of the last good read stay; under a key the board refused, none do, as
            // in the menu (CC-6): nothing read with it counts any more.
            if status == .notPaired {
                #expect(shown.inProgress == nil && shown.counts == nil && shown.waiting == nil, "\(status)")
            } else {
                #expect(shown.inProgress?.rows.count == 2 && shown.counts != nil, "\(status)")
            }
            #expect(shown.loading == nil)
        }
    }

    @Test func theCoreNotRunningAndACoreStartedAgainMarkTheRows() {
        let stopped = room(view(), core: .stopped)
        #expect(
            stopped.notice?.text
                == "Not updating while the core is stopped. These rows are from the last read, 1\(nb)min ago. "
                + "Quit CC and open it again to start the core.")
        #expect(stopped.notice?.tone == .warning)
        #expect(stopped.inProgress?.rows.count == 2)
        let starting = room(view(), core: .starting)
        #expect(starting.notice?.text == "Not updating while the core starts again. These rows are from the last read, 1\(nb)min ago.")
        let stale = room(view(), isStale: true)
        #expect(
            stale.notice?.text
                == "From before the core started again: these rows are from the last read, 1\(nb)min ago, and update at the board's next read.")
        #expect(stale.notice?.tone == .info)
        #expect(stale.inProgress?.rows.count == 2)
    }

    @Test func theCoreStoppedBeforeAnyReadSaysWhatToDo() {
        let line = Notice(
            tone: .warning, text: "The core stopped before it read pow/cc-app. Quit CC and open it again to start the core.", button: nil)
        let none = StudioPresenter.room(board, held: nil, core: .stopped, context: context)
        #expect(none.notice == line)
        #expect(none.loading == RoomLoading(text: "Nothing has been read from pow/cc-app yet.", isBusy: false))
        #expect(none.lastRead == "Not read yet")
        // Its first read failed, then the core stopped: the same line.
        let failed = StudioPresenter.room(
            board, held: StudioState.Held(view: BoardView.Snapshot(board: "pow/cc-app", status: .unreachable, message: "Could not reach it.")),
            core: .stopped, context: context)
        #expect(failed.notice == line)
    }

    @Test func aBoardWithNothingReadYetSaysSo() {
        let unread = StudioPresenter.room(board, held: nil, core: .running(version: "0.4.0"), context: context)
        #expect(unread.loading == RoomLoading(text: "Reading pow/cc-app for the first time…", isBusy: true))
        #expect(unread.lastRead == "Updating…")
        #expect(unread.counts == nil && unread.inProgress == nil && unread.waiting == nil && unread.zones == nil)
        let refused = StudioPresenter.room(
            board, held: StudioState.Held(view: BoardView.Snapshot(board: "pow/cc-app", status: .notPaired)),
            core: .running(version: "0.4.0"), context: context)
        #expect(refused.loading == RoomLoading(text: "Nothing has been read from pow/cc-app yet.", isBusy: false))
        #expect(refused.lastRead == "Not read yet")
        #expect(refused.notice?.button?.label == "Pair again")
    }

    @Test func thisMacSaysWhetherTheCoreRunsAndWithWhichVersion() {
        #expect(StudioPresenter.thisMac(.running(version: "0.4.0")).core == "Core running · cc-core 0.4.0")
        #expect(StudioPresenter.thisMac(.stopped).core == "The core stopped")
        #expect(StudioPresenter.thisMac(.starting).core == "Starting the core…")
        #expect(StudioPresenter.thisMac(.stopped).coreTone == .warning)
        #expect(StudioPresenter.thisMac(.starting).coreTone == nil)
        let card = StudioPresenter.thisMac(.stopped)
        #expect(card.note == "This Mac's keys read, and send a decision only once you confirm it with Touch ID.")
        #expect(card.pair == "Pair a board…")
    }
}

/// What the Studio holds as the app hands it views and the core's states.
@Suite struct StudioStateTests {
    let ccApp = BoardName(tenant: "pow", repo: "cc-app")!
    let commitcycle = BoardName(tenant: "pow", repo: "commitcycle")!

    func read(_ board: String, at time: String, tasks: Int = 1) -> BoardView.Snapshot {
        BoardView.Snapshot(
            board: board, status: .ok, lastOkAt: time,
            counts: BoardView.Counts(triage: 0, todo: 0, inProgress: tasks, inReview: 0, done: 0, canceled: 0),
            inProgress: BoardView.Rows(rows: (0..<tasks).map { BoardView.InProgressTask(id: "CC-\($0)", title: "Task \($0)", grant: .noGrant) }))
    }

    @Test func theBoardsArePairedAndReadOnesInOrderAndTheFirstIsShown() {
        var state = StudioState()
        #expect(state.shown == nil)
        state.pair([commitcycle, ccApp])
        #expect(state.boards == [ccApp, commitcycle])
        #expect(state.shown == ccApp)
        state.select(commitcycle)
        #expect(state.shown == commitcycle)
        state.pair([ccApp])
        #expect(state.shown == ccApp)
        state.receive(read("pow/commitcycle", at: "2026-12-12T09:59:00Z"))
        #expect(state.boards == [ccApp, commitcycle])
        state.remove("pow/commitcycle")
        #expect(state.boards == [ccApp])
    }

    @Test func aCoreStartedAgainLeavesEachRoomStaleUntilItsFirstRead() {
        var state = StudioState(paired: [ccApp])
        state.coreChanged(.running(version: "0.4.0"))
        state.receive(read("pow/cc-app", at: "2026-12-12T09:59:00Z", tasks: 2))
        #expect(state.views[ccApp]?.isStale == false)

        state.coreChanged(.stopped)
        state.coreChanged(.starting)
        #expect(state.views[ccApp]?.isStale == false)
        state.coreChanged(.running(version: "0.4.0"))
        #expect(state.views[ccApp]?.isStale == true)

        // The new core's first view has read nothing yet: the rows read before stay, stale.
        state.receive(BoardView.Snapshot(board: "pow/cc-app", status: .unchecked))
        #expect(state.views[ccApp]?.isStale == true)
        #expect(state.views[ccApp]?.view.status == .unchecked)
        #expect(state.views[ccApp]?.view.inProgress?.rows.count == 2)
        #expect(state.views[ccApp]?.view.lastOkAt == "2026-12-12T09:59:00Z")

        // Its first read replaces them.
        state.receive(read("pow/cc-app", at: "2026-12-12T10:00:05Z", tasks: 1))
        #expect(state.views[ccApp]?.isStale == false)
        #expect(state.views[ccApp]?.view.inProgress?.rows.count == 1)
    }

    @Test func theFirstCoreMarksNothingStale() {
        var state = StudioState(paired: [ccApp])
        state.receive(read("pow/cc-app", at: "2026-12-12T09:59:00Z"))
        state.coreChanged(.running(version: "0.4.0"))
        #expect(state.views[ccApp]?.isStale == false)
    }
}

/// The appearance store, and the actions value's fourteen members.
@Suite @MainActor struct StudioActionsTests {
    @Test func theActionsValueHasExactlyFourteenMembers() {
        let labels = Mirror(reflecting: StudioActions.none).children.compactMap(\.label)
        // The fifth, CC-7's: the Notifications window. The sixth, CC-29's: a decision, which
        // opens the confirmation sheet and sends nothing itself. The seventh, CC-33's: more of
        // a task's page, which reads and writes nothing. The eighth, CC-35's: the pasteboard.
        // The ninth, CC-36's: Export. The tenth, CC-38's: a form, whose write goes through the
        // same sheet. The eleventh, CC-39's: a plan's step, whose write goes through it too.
        // The twelfth, CC-50's: another world, which shows the boards another way. The
        // thirteenth, CC-57's: an open panel for a checkout, claude or cycle on this Mac. The
        // fourteenth, CC-64's: an SSH host added to the sessions page's Machines, or removed.
        #expect(
            labels == [
                "open", "readAgain", "showPairing", "setAppearance", "showNotifications", "decide", "showMore", "copy",
                "exportBoard", "compose", "plan", "showWorld", "choose", "hosts",
            ])
    }

    @Test func theAppearanceIsKeptUnderOneKeyAndOnlyThere() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AppearanceStore(defaults: defaults)
        #expect(store.appearance == .system)
        store.appearance = .dark
        #expect(defaults.string(forKey: "appearance") == "dark")
        #expect(AppearanceStore(defaults: defaults).appearance == .dark)
        store.appearance = .system
        #expect(defaults.string(forKey: "appearance") == "system")
        let keys = Set((defaults.persistentDomain(forName: suite) ?? [:]).keys)
        #expect(keys == ["appearance"])
        #expect(keys.isSubset(of: AppDefaults.owned))
        // The third, CC-7's: the kinds of notification turned off, board by board; the fourth,
        // CC-28's: whether the Island shows; the fifth, CC-50's: the world a person chose; the
        // sixth to the eighth, CC-57's: each board's checkout on this Mac, and the claude and the
        // cycle a person chose; the ninth, CC-64's: the SSH hosts a person named in Machines; the
        // tenth, CC-65's: the codex a person chose.
        #expect(
            AppDefaults.owned == [
                "appearance", "onboardingFinished", "notifications", "showIsland", "world", "checkouts", "claudePath", "cyclePath",
                "sshHosts", "codexPath",
            ])
    }

    @Test func theModelKeepsTheChoiceThenHandsItToTheApp() {
        let applied = Applied()
        let actions = StudioActions(open: { _ in }, readAgain: { _ in }, showPairing: {}, setAppearance: { applied.list.append($0) })
        let store = AppearanceStore(holding: .system)
        let model = StudioModel(links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: store, actions: actions)
        var changes = 0
        model.onChange = { changes += 1 }
        model.actions.setAppearance(.light)
        #expect(store.appearance == .light)
        #expect(applied.list == [.light])
        #expect(model.screen.appearance == .light)
        #expect(changes == 1)
    }
}

/// The appearances the app was asked to apply, in order.
@MainActor final class Applied {
    var list: [Appearance] = []
}
