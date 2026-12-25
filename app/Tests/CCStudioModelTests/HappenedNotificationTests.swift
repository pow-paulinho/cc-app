import CCBoardView
import CCFixtures
import Foundation
import Testing
@testable import CCStudioModel

/// What happened on a board (CC-32): a request decided, and a task closed, sent back, paused or
/// canceled, from the board's own events the view lists; and a grant expired, from the grant's
/// own end. The views are as the core makes them from the board's feed (core/test/board/
/// happened.test.ts reads its recorded page); the notifier runs on CC-7's rig, with every kind
/// on, a clock the test sets, and a center that records what it is handed.
@MainActor
@Suite struct HappenedNotificationTests {
    typealias Rig = NotificationTests.Rig
    let ccApp = BoardName(tenant: "pow", repo: "cc-app")!
    let commitcycle = BoardName(tenant: "pow", repo: "commitcycle")!
    static let start = NotificationTests.start

    static func iso(_ date: Date) -> String {
        NotificationTests.iso(date)
    }

    /// The events of the recorded page, as the core lists them (happened.test.ts), the board
    /// having written the first `seconds` after `from` and each a second after the one before.
    static func recorded(from: Date) -> [BoardView.Event] {
        let rows: [(BoardView.EventKind, String, String?, BoardView.Mode?)] = [
            (.approved, "CC-12", "Release and signing", .write),
            (.denied, "CC-13", "Database schema", .read),
            (.closed, "CC-10", nil, nil),
            (.sentBack, "CC-11", nil, nil),
            (.paused, "CC-16", nil, nil),
            (.paused, "CC-17", nil, nil),
            (.canceled, "CC-18", nil, nil),
            (.approved, "CC-21", nil, nil),
        ]
        return rows.enumerated().map { index, row in
            BoardView.Event(
                t: iso(from + TimeInterval(index)), kind: row.0, taskId: row.1, taskTitle: "Title of \(row.1)", zoneName: row.2,
                mode: row.3)
        }
        .reversed()
    }

    /// A board's view: no request pending and nothing In Review, the tasks In Progress with
    /// their grants, and the events, newest first, when the core lists them.
    func view(
        _ events: [BoardView.Event]? = nil, inProgress: [(String, BoardView.Grant)] = [], requests: [String] = [],
        board: BoardName? = nil
    ) -> BoardView.Snapshot {
        BoardView.Snapshot(
            board: (board ?? ccApp).description, status: .ok, lastOkAt: Self.iso(Self.start),
            inProgress: BoardView.Rows(rows: inProgress.map { BoardView.InProgressTask(id: $0.0, title: "Title of \($0.0)", grant: $0.1) }),
            inReview: BoardView.Rows(rows: []),
            requests: BoardView.Rows(rows: requests.map {
                BoardView.AccessRequest(
                    id: $0, taskId: "CC-1", zoneId: "schema", mode: .write, reason: "r", alternative: "a", requestedBy: "agent")
            }),
            events: events.map { BoardView.Rows(rows: $0) })
    }

    func grant(at end: Date) -> BoardView.Grant {
        .granted(expires: Self.iso(end), zones: BoardView.Rows(rows: []))
    }

    /// Every kind on: the person's settings until they turn one off.
    func rig(_ boards: [BoardName]? = nil, center: RecordingNotificationCenter = RecordingNotificationCenter(), store: NotificationLedgerStore = NotificationLedgerMemory()) -> Rig {
        Rig(boards: boards ?? [ccApp], center: center, store: store, settings: NotificationSettingsStore())
    }

    // MARK: - Once each, in the board's words

    @Test func eachEventIsAnnouncedOnceInOneLineInTheBoardsWordsAndOpensItsPageInTheApp() async {
        let rig = rig()
        // The board's first read: the app was paired with it now.
        await rig.receive(view())
        #expect(rig.ledger?.boards["pow/cc-app"]?.since == Self.start)

        // The core read the board's feed: its events, after the pairing.
        rig.now = Self.start + 60
        let events = Self.recorded(from: Self.start + 10)
        await rig.receive(view(Array(events.suffix(4))))
        #expect(rig.center.posted.map(\.line) == [
            "CC-11 was sent back · Title of CC-11", "CC-10 was closed · Title of CC-10",
            "Access denied on pow/cc-app · CC-13: read on Database schema",
            "Access approved on pow/cc-app · CC-12: write on Release and signing",
        ])
        #expect(rig.center.posted.map(\.kind) == [.sentBack, .closed, .decided, .decided])
        #expect(rig.center.posted.map(\.place) == [.task(ccApp, "CC-11"), .task(ccApp, "CC-10"), .requests(ccApp), .requests(ccApp)])
        // A task's names the board under its title, as a hand-in does.
        #expect(rig.center.posted.first?.subtitle == "pow/cc-app")

        rig.now = Self.start + 70
        await rig.receive(view(events))
        #expect(rig.center.posted.suffix(4).map(\.line) == [
            "Access approved on pow/cc-app · CC-21", "CC-18 was canceled · Title of CC-18", "CC-17 was paused · Title of CC-17",
            "CC-16 was paused · Title of CC-16",
        ])
        #expect(rig.center.posted.count == 8)
        // Each opens a page inside the app, and reads it back from its payload: never the console.
        for notification in rig.center.posted {
            #expect(notification.place.isInApp && notification.place.console == nil, "\(notification.id)")
            #expect(NotificationPayload.place(notification.payload) == notification.place)
            #expect(!notification.line.contains("\n"))
        }

        // The same events again, and again: nothing more.
        rig.now = Self.start + 100
        await rig.receive(view(events))
        rig.now = Self.start + 130
        await rig.receive(view(events + [], inProgress: [("CC-2", .noGrant)]))
        #expect(rig.center.posted.count == 8)
        #expect(rig.center.scheduled.isEmpty)
    }

    @Test func acrossARelaunchNothingIsAnnouncedAgainAndWhatCameWhileCCWasClosedIsAnnouncedOnceWithinTheFive() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cc-happened-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("notifications.json")
        let rig = rig(store: NotificationLedgerFile(url: url))
        await rig.receive(view())
        rig.now = Self.start + 60
        let events = Self.recorded(from: Self.start + 10)
        await rig.receive(view(Array(events.suffix(2))))
        #expect(rig.center.posted.count == 2)
        rig.notifier.stop()

        // CC quits, and opens again five minutes later: a new core lists what its feed reads of
        // the 15 minutes before, the two announced and six that came while CC was closed.
        let center = RecordingNotificationCenter()
        let again = Rig(boards: [ccApp], center: center, store: NotificationLedgerFile(url: url), settings: NotificationSettingsStore())
        again.now = Self.start + 360
        await again.receive(view(events, requests: []))
        #expect(center.posted.count == 6)
        #expect(center.posted.prefix(5).map(\.id) == events.prefix(5).map { "event|pow/cc-app|\(NotificationPresenter.eventKey($0))" })
        #expect(center.posted.last?.line == "1 more on pow/cc-app since you last opened CC")
        #expect(center.posted.last?.place == .room(ccApp))

        // And once: the launch after announces none of them.
        again.notifier.stop()
        let third = Rig(boards: [ccApp], center: center, store: NotificationLedgerFile(url: url), settings: NotificationSettingsStore())
        third.now = Self.start + 420
        await third.receive(view(events))
        #expect(center.posted.count == 6)
        // The file holds ids and times only: no title, no zone's name.
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("Title of") && !text.contains("Release and signing") && !text.contains("Database schema"))
        #expect(NotificationLedgerFile(url: url).load()?.boards["pow/cc-app"]?.events?.count == 8)
    }

    @Test func theyCountWithTheRequestsAndHandInsInTheFiveARefreshNotifies() async {
        let rig = rig()
        await rig.receive(view())
        rig.now = Self.start + 60
        let events = Self.recorded(from: Self.start + 10)
        await rig.receive(view(Array(events.prefix(4)), requests: ["REQ-3", "REQ-2", "REQ-1"]))
        #expect(rig.center.posted.map(\.kind) == [.requests, .requests, .requests, .decided, .canceled, nil])
        #expect(rig.center.posted.last?.line == "2 more on pow/cc-app")
    }

    // MARK: - Never older than the pairing, or the catch-up window

    @Test func noEventIsAnnouncedThatTheBoardWroteBeforeThePairingOrLongerAgoThanTheCatchUpWindow() async {
        let rig = rig()
        // The first read lists what the feed read of the 15 minutes before it: nothing of it.
        await rig.receive(view(Self.recorded(from: Self.start - 600)))
        #expect(rig.center.posted.isEmpty)

        // Of what follows, only what the board wrote after the first read, within 30 minutes.
        rig.now = Self.start + 3_600
        let late = [
            BoardView.Event(t: Self.iso(Self.start + 3_600 - 29 * 60), kind: .closed, taskId: "CC-30", taskTitle: "In the window"),
            BoardView.Event(t: Self.iso(Self.start + 3_600 - 31 * 60), kind: .closed, taskId: "CC-31", taskTitle: "Too old"),
            BoardView.Event(t: Self.iso(Self.start - 1), kind: .closed, taskId: "CC-32", taskTitle: "Before the pairing"),
        ]
        await rig.receive(view(late + Self.recorded(from: Self.start - 600)))
        #expect(rig.center.posted.map(\.line) == ["CC-30 was closed · In the window"])
        // Only the events still within the window are kept.
        #expect(rig.ledger?.boards["pow/cc-app"]?.events?.keys.sorted() == ["closed|CC-30|\(Self.iso(Self.start + 3_600 - 29 * 60))"])
        #expect(NotificationPresenter.catchUp == 30 * 60)
    }

    @Test func aLedgerAnEarlierAppKeptStandsForThePairingAtItsNextRead() async throws {
        // As CC-7 wrote it: no time of the first read, no events, no ends.
        let json = #"{"version":1,"boards":{"pow/cc-app":{"requests":{},"in_review":{},"grants":{}}}}"#
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cc-happened-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("notifications.json")
        try Data(json.utf8).write(to: url)
        let file = NotificationLedgerFile(url: url)
        #expect(file.load()?.boards["pow/cc-app"] == NotificationLedger.Board(requests: [:], inReview: [:]))

        let rig = rig(store: file)
        rig.now = Self.start + 60
        await rig.receive(view(Self.recorded(from: Self.start), inProgress: [("CC-2", grant(at: Self.start + 30))]))
        #expect(rig.center.posted.isEmpty)
        #expect(file.load()?.boards["pow/cc-app"]?.since == Self.start + 60)
    }

    // MARK: - A grant expired

    @Test func aGrantExpiredIsScheduledAtItsEndMovedByARenewalAndTakenBackWhenTheTaskLeavesInProgress() async {
        let rig = rig()
        await rig.receive(view(inProgress: [("CC-2", grant(at: Self.start + 3 * 3_600))]))
        let expired = rig.center.pending["expired|pow/cc-app|CC-2"]
        #expect(expired?.at == Self.start + 3 * 3_600)
        #expect(expired?.notification.line == "Grant expired · CC-2 · Title of CC-2")
        #expect(expired?.notification.subtitle == "pow/cc-app")
        #expect(expired?.notification.place == .task(ccApp, "CC-2"))
        // Beside CC-7's grant about to end, of its own.
        #expect(rig.center.pending.keys.sorted() == ["expired|pow/cc-app|CC-2", "grant|pow/cc-app|CC-2"])

        // The same view again: nothing more.
        rig.now = Self.start + 60
        await rig.receive(view(inProgress: [("CC-2", grant(at: Self.start + 3 * 3_600))]))
        #expect(rig.center.scheduled.filter { $0.notification.kind == .expired }.count == 1)

        // Renewed: moved, under the same identifier.
        rig.now = Self.start + 120
        await rig.receive(view(inProgress: [("CC-2", grant(at: Self.start + 8 * 3_600))]))
        #expect(rig.center.scheduled.filter { $0.notification.kind == .expired }.count == 2)
        #expect(rig.center.pending["expired|pow/cc-app|CC-2"]?.at == Self.start + 8 * 3_600)

        // Closed: it leaves In Progress, and the list names every row.
        rig.now = Self.start + 180
        await rig.receive(view(inProgress: []))
        #expect(rig.center.cancelled.contains("expired|pow/cc-app|CC-2"))
        #expect(rig.center.pending.isEmpty)
        #expect(rig.center.posted.isEmpty)
    }

    @Test func aGrantThatExpiredWhileCCWasClosedShowsOnceAtTheLaunchAndNeverIfItEndedBeforeThePairingOrLongAgo() async {
        let store = NotificationLedgerMemory()
        let rig = rig(store: store)
        await rig.receive(view(inProgress: [("CC-3", grant(at: Self.start - 60))]))
        // Ended before the first read: nothing.
        #expect(rig.center.posted.isEmpty)
        rig.notifier.stop()

        // Twenty minutes later, a launch: CC-2's grant, issued and ended while CC was closed,
        // shows once, at once; CC-4's, which ended 40 minutes after the pairing and 31 minutes
        // before now, shows nothing.
        let center = RecordingNotificationCenter()
        let again = Rig(boards: [ccApp], center: center, store: store, settings: NotificationSettingsStore())
        again.now = Self.start + 71 * 60
        let lists: [(String, BoardView.Grant)] = [
            ("CC-2", grant(at: Self.start + 70 * 60)), ("CC-3", grant(at: Self.start - 60)), ("CC-4", grant(at: Self.start + 40 * 60)),
        ]
        await again.receive(view(inProgress: lists))
        #expect(center.posted.map(\.line) == ["Grant expired · CC-2 · Title of CC-2"])
        again.now = Self.start + 72 * 60
        await again.receive(view(inProgress: lists))
        again.notifier.stop()
        let third = Rig(boards: [ccApp], center: center, store: store, settings: NotificationSettingsStore())
        third.now = Self.start + 73 * 60
        await third.receive(view(inProgress: lists))
        #expect(center.posted.count == 1)
        #expect(center.scheduled.filter { $0.notification.kind == .expired }.isEmpty)
    }

    @Test func atALaunchAGrantExpiredStillToShowIsHandedToTheCenterAgainAndOnlyThen() async {
        let store = NotificationLedgerMemory()
        let center = RecordingNotificationCenter()
        let rig = rig(center: center, store: store)
        let lists: [(String, BoardView.Grant)] = [("CC-2", grant(at: Self.start + 3 * 3_600))]
        await rig.receive(view(inProgress: lists))
        rig.now = Self.start + 60
        await rig.receive(view(inProgress: lists))
        #expect(center.scheduled.filter { $0.notification.kind == .expired }.count == 1)
        rig.launch()
        await rig.receive(view(inProgress: lists))
        #expect(center.scheduled.filter { $0.notification.kind == .expired }.count == 2)
        #expect(center.scheduled.last { $0.notification.kind == .expired }?.at == Self.start + 3 * 3_600)
    }

    // MARK: - The switches

    @Test func aKindTurnedOffStopsAtOnceAndTurnedOnAgainAnnouncesNothingThatHappenedMeanwhile() async {
        let rig = rig([ccApp, commitcycle])
        await rig.receive(view(inProgress: [("CC-2", grant(at: Self.start + 30 * 60))]))
        await rig.receive(view(board: commitcycle))
        #expect(rig.center.pending["expired|pow/cc-app|CC-2"] != nil)

        // Off on pow/cc-app: its grant expired is taken back at once.
        rig.notifier.set(.expired, on: false, for: ccApp)
        rig.notifier.set(.closed, on: false, for: ccApp)
        await rig.notifier.settled()
        #expect(rig.center.cancelled == ["expired|pow/cc-app|CC-2"])
        #expect(rig.center.pending["expired|pow/cc-app|CC-2"] == nil)

        // A close on each board, and the grant ends: only the other board's close shows.
        rig.now = Self.start + 31 * 60
        let close = [BoardView.Event(t: Self.iso(Self.start + 30 * 60), kind: .closed, taskId: "CC-5", taskTitle: "Closed")]
        await rig.receive(view(close, inProgress: [("CC-2", grant(at: Self.start + 30 * 60))]))
        await rig.receive(view(close, board: commitcycle))
        #expect(rig.center.posted.map(\.id) == ["event|pow/commitcycle|closed|CC-5|\(Self.iso(Self.start + 30 * 60))"])

        // On again: what happened while it was off was seen, and announces nothing.
        rig.notifier.set(.expired, on: true, for: ccApp)
        rig.notifier.set(.closed, on: true, for: ccApp)
        await rig.notifier.settled()
        #expect(rig.center.posted.count == 1)
        #expect(rig.center.pending["expired|pow/cc-app|CC-2"] == nil)

        // Off then on while a grant is still ahead: scheduled again.
        rig.now = Self.start + 32 * 60
        await rig.receive(view(close, inProgress: [("CC-2", grant(at: Self.start + 5 * 3_600))]))
        #expect(rig.center.pending["expired|pow/cc-app|CC-2"]?.at == Self.start + 5 * 3_600)
        rig.notifier.set(.expired, on: false, for: ccApp)
        await rig.notifier.settled()
        #expect(rig.center.pending["expired|pow/cc-app|CC-2"] == nil)
        rig.notifier.set(.expired, on: true, for: ccApp)
        await rig.notifier.settled()
        #expect(rig.center.pending["expired|pow/cc-app|CC-2"]?.at == Self.start + 5 * 3_600)
    }

    @Test func aKindTurnedOffDropsWhatOfItWaitsForThePersonsAnswer() async {
        let record = RecordingNotificationCenter(authorization: .notDetermined)
        let slow = SlowAskCenter(record)
        let rig = Rig(boards: [ccApp], center: record, through: slow, settings: NotificationSettingsStore())
        rig.model.received(view())
        await rig.notifier.handed()
        // A close and a cancel come while macOS asks the person: both wait for the answer.
        rig.now = Self.start + 60
        rig.model.received(view([
            BoardView.Event(t: Self.iso(Self.start + 30), kind: .canceled, taskId: "CC-6", taskTitle: "Canceled"),
            BoardView.Event(t: Self.iso(Self.start + 20), kind: .closed, taskId: "CC-5", taskTitle: "Closed"),
        ]))
        await rig.notifier.handed()
        #expect(record.posted.isEmpty)
        // The person turns closes off before answering: the close is dropped at once.
        rig.notifier.set(.closed, on: false, for: ccApp)
        slow.answer()
        await rig.notifier.settled()
        #expect(record.posted.map(\.line) == ["CC-6 was canceled · Canceled"])
    }

    @Test func eachKindHasItsSwitchOnByDefaultAndKeptAcrossLaunches() throws {
        let suite = "cc-happened-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = NotificationSettingsStore(defaults: defaults)
        for kind in NotificationKind.allCases {
            #expect(store.settings.isOn(kind, for: ccApp), "\(kind)")
        }
        var settings = store.settings
        settings.set(.sentBack, on: false, for: ccApp)
        settings.set(.expired, on: false, for: commitcycle)
        store.settings = settings
        // The next launch reads them back.
        let next = NotificationSettingsStore(defaults: defaults).settings
        #expect(next.isOn(.sentBack, for: ccApp) == false)
        #expect(next.isOn(.expired, for: commitcycle) == false)
        #expect(next.isOn(.expired, for: ccApp))
        #expect(next.defaultsValue == ["pow/cc-app": ["sent_back"], "pow/commitcycle": ["expired"]])
        // Each has a switch in the window, on every board.
        let screen = NotificationsPresenter.screen(boards: [ccApp], settings: next, authorization: .allowed)
        #expect(Set(screen.boards[0].switches.map(\.kind)) == Set(NotificationKind.allCases))
        #expect(screen.boards[0].switches.first { $0.kind == .sentBack }?.isOn == false)
        #expect(screen.boards[0].switches.first { $0.kind == .sentBack }?.voiceOver == "Tasks sent back on pow/cc-app")
    }

    @Test func unpairingABoardTakesBackItsGrantsExpiredStillToShow() async {
        let rig = rig()
        await rig.receive(view(inProgress: [("CC-2", grant(at: Self.start + 3 * 3_600))]))
        rig.model.paired([])
        rig.model.removed("pow/cc-app")
        await rig.notifier.settled()
        #expect(rig.center.cancelled == ["grant|pow/cc-app|CC-2", "expired|pow/cc-app|CC-2"])
        #expect(rig.ledger?.boards["pow/cc-app"] == nil)
    }
}
