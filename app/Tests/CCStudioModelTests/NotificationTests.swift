import CCBoardView
import CCFixtures
import Foundation
import Testing
@testable import CCStudioModel

/// Notifications (CC-7): what the presenter decides from the reader's views, with a clock the
/// test sets, a ledger in memory or in a file, and a notification center that records what
/// it is handed. Every decision is here, on Linux; macOS only hands the result to the user
/// notification center.
@MainActor
@Suite struct NotificationTests {
    let ccApp = BoardName(tenant: "pow", repo: "cc-app")!
    let commitcycle = BoardName(tenant: "pow", repo: "commitcycle")!
    /// 2026-12-12 10:00:00 UTC.
    static let start = Date(timeIntervalSince1970: 1_797_069_600)
    /// The settings CC-7's tests run with: every kind on but grants expired (CC-32), which
    /// schedules a notification of its own beside each grant about to end, and which
    /// ``HappenedNotificationTests`` tests. Each test that sets its own adds it.
    static let cc7: Set<NotificationKind> = [.expired]
    static let cc7Settings = NotificationSettings(off: [
        BoardName(tenant: "pow", repo: "cc-app")!: cc7, BoardName(tenant: "pow", repo: "commitcycle")!: cc7,
    ])

    // MARK: - A board as the reader gives it

    /// A board's lists: requests and tasks In Review by id, the first `rows` of each as rows and
    /// the rest as ids the list left out, and the tasks In Progress with their grants.
    struct Lists {
        var requests: [String] = []
        var inReview: [String] = []
        var inProgress: [(String, BoardView.Grant)] = []
        /// How many rows each list lists: the rest are ids, up to `ids`, then a count only.
        var rows = 20
        var ids = 100
    }

    func view(_ lists: Lists, board: BoardName? = nil) -> BoardView.Snapshot {
        func capped<Row>(_ all: [Row], id: (Row) -> String) -> BoardView.Rows<Row> {
            let shown = Array(all.prefix(lists.rows))
            let rest = all.dropFirst(lists.rows)
            let ids = rest.prefix(lists.ids).map(id)
            return BoardView.Rows(rows: shown, leftOut: rest.count, leftOutIds: rest.isEmpty ? nil : Array(ids))
        }
        let requests = lists.requests.map {
            BoardView.AccessRequest(
                id: $0, taskId: "CC-1", zoneId: "schema", mode: .write, reason: "SECRET-REASON ccm_0123456789abcdef0123456789abcdef",
                alternative: "Leave it", requestedBy: "agent@example.com")
        }
        let review = lists.inReview.map { BoardView.ReviewTask(id: $0, title: "Title of \($0)") }
        let progress = lists.inProgress.map { BoardView.InProgressTask(id: $0.0, title: "Title of \($0.0)", grant: $0.1) }
        return BoardView.Snapshot(
            board: (board ?? ccApp).description, status: .ok, lastOkAt: "2026-12-12T09:59:00.000Z",
            inProgress: capped(progress, id: \.id), inReview: capped(review, id: \.id), requests: capped(requests, id: \.id))
    }

    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    func granted(in seconds: TimeInterval, zones: [TimeInterval] = [], from now: Date = NotificationTests.start) -> BoardView.Grant {
        .granted(
            expires: Self.iso(now + seconds),
            zones: BoardView.Rows(rows: zones.map { BoardView.GrantZone(id: "schema", mode: .write, expires: Self.iso(now + $0)) }))
    }

    // MARK: - A notifier on a model

    /// The app's notifier, on a model the test hands views to, with a clock it sets.
    @MainActor final class Rig {
        let model: StudioModel
        /// What the center was handed.
        let center: RecordingNotificationCenter
        /// The center the notifier hands it to: `center`, or one in front of it.
        let through: any CCNotificationCenter
        let store: NotificationLedgerStore
        let settings: NotificationSettingsStore
        var now: Date
        var mayAsk = true
        private(set) var notifier: Notifier!

        init(
            boards: [BoardName], center: RecordingNotificationCenter = RecordingNotificationCenter(),
            through: (any CCNotificationCenter)? = nil,
            store: NotificationLedgerStore = NotificationLedgerMemory(),
            settings: NotificationSettingsStore = NotificationSettingsStore(holding: NotificationTests.cc7Settings),
            now: Date = NotificationTests.start
        ) {
            model = StudioModel(
                links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
                actions: .none, state: StudioState(paired: boards, core: .running(version: "0.1.0")))
            self.center = center
            self.through = through ?? center
            self.store = store
            self.settings = settings
            self.now = now
            launch()
        }

        /// The app starts: a new notifier, on what the store keeps.
        func launch() {
            notifier?.stop()
            let notifier = Notifier(center: through, store: store, settings: settings, clock: { [unowned self] in self.now }, mayAsk: { [unowned self] in self.mayAsk })
            self.notifier = notifier
            notifier.watch(model)
        }

        /// The reader hands the model a board's view, and the notifier has handed the center
        /// what it decided.
        func receive(_ view: BoardView.Snapshot) async {
            model.received(view)
            await notifier.settled()
        }

        var ledger: NotificationLedger? { store.load() }
    }

    // MARK: - Once, and never again

    @Test func theFirstReadOfABoardRecordsWhatIsPendingAndInReviewAndNotifiesNone() async {
        let rig = Rig(boards: [ccApp])
        await rig.receive(view(Lists(requests: ["REQ-2", "REQ-1"], inReview: ["CC-4"])))
        #expect(rig.center.posted.isEmpty)
        #expect(rig.center.scheduled.isEmpty)
        let record = rig.ledger?.boards["pow/cc-app"]
        #expect(record?.requests?.keys.sorted() == ["REQ-1", "REQ-2"])
        #expect(record?.inReview?.keys.sorted() == ["CC-4"])
        // Nothing asked: there was nothing to show.
        #expect(rig.center.asks == 0)
    }

    @Test func eachKindFiresOnceForANewItemAndNeverAgainForTheSameItemAcrossARestart() async throws {
        let store = NotificationLedgerMemory()
        let rig = Rig(boards: [ccApp], store: store)
        var lists = Lists(requests: ["REQ-1"], inReview: ["CC-4"], inProgress: [("CC-2", granted(in: 8 * 3_600))])
        await rig.receive(view(lists))
        #expect(rig.center.posted.isEmpty)
        // The grant is scheduled from the first read: a reminder ahead, not news of the past.
        #expect(rig.center.pending.keys.sorted() == ["grant|pow/cc-app|CC-2"])
        #expect(rig.center.pending["grant|pow/cc-app|CC-2"]?.at == Self.start + 8 * 3_600 - 15 * 60)

        // A new request and a hand-in.
        rig.now = Self.start + 60
        lists.requests = ["REQ-2", "REQ-1"]
        lists.inReview = ["CC-5", "CC-4"]
        await rig.receive(view(lists))
        #expect(rig.center.posted.map(\.line) == [
            "Access request on pow/cc-app · REQ-2: write to schema", "CC-5 is in review · Title of CC-5",
        ])
        #expect(rig.center.posted.map(\.place) == [.requests(ccApp), .task(ccApp, "CC-5")])
        #expect(rig.center.posted.first?.id == "request|pow/cc-app|REQ-2")
        #expect(rig.center.posted.last?.id == "hand-in|pow/cc-app|CC-5|\(Int((Self.start + 60).timeIntervalSince1970))")

        // The same items again, at the next refresh: nothing.
        rig.now = Self.start + 120
        lists.inReview = ["CC-4", "CC-5"]
        await rig.receive(view(lists))
        #expect(rig.center.posted.count == 2)

        // The grant's notification shows, and the app restarts: the same items, nothing more.
        rig.now = Self.start + 8 * 3_600 - 10 * 60
        rig.center.clearRecord()
        rig.launch()
        await rig.receive(view(lists))
        #expect(rig.center.posted.isEmpty)
        #expect(rig.center.scheduled.isEmpty)
        #expect(rig.center.cancelled.isEmpty)
    }

    @Test func aHandInIsAStayInReviewATaskSentBackAndHandedInAgainNotifiesAgain() async {
        let rig = Rig(boards: [ccApp])
        var lists = Lists(inReview: ["CC-4"])
        await rig.receive(view(lists))
        lists.inReview = []
        rig.now = Self.start + 60
        await rig.receive(view(lists))
        #expect(rig.ledger?.boards["pow/cc-app"]?.inReview == [:])
        lists.inReview = ["CC-4"]
        rig.now = Self.start + 120
        await rig.receive(view(lists))
        #expect(rig.center.posted.map(\.id) == ["hand-in|pow/cc-app|CC-4|\(Int((Self.start + 120).timeIntervalSince1970))"])
        // An edit moves the task's updated_at, and nothing else: no notification.
        var edited = view(lists)
        edited.inReview?.rows[0].updatedAt = "2026-12-12T10:05:00.000Z"
        rig.now = Self.start + 180
        await rig.receive(edited)
        #expect(rig.center.posted.count == 1)
    }

    @Test func itemsThatArrivedWhileTheAppWasClosedNotifyAtTheLaunchAtMostFiveThenOneSummaryThatOpensTheRoom() async {
        let store = NotificationLedgerMemory()
        let rig = Rig(boards: [ccApp], store: store)
        await rig.receive(view(Lists(requests: ["REQ-1"], inReview: ["CC-4"])))
        rig.notifier.stop()

        // While the app was closed: five requests and two hand-ins.
        rig.now = Self.start + 3_600
        let lists = Lists(requests: ["REQ-7", "REQ-6", "REQ-5", "REQ-4", "REQ-3", "REQ-1"], inReview: ["CC-9", "CC-8", "CC-4"])
        rig.model.received(view(lists))
        #expect(rig.center.posted.isEmpty)

        rig.launch()
        await rig.notifier.settled()
        let posted = rig.center.posted
        #expect(posted.count == 6)
        #expect(posted.prefix(5).map(\.id) == ["REQ-7", "REQ-6", "REQ-5", "REQ-4", "REQ-3"].map { "request|pow/cc-app|\($0)" })
        #expect(posted.last?.line == "2 more on pow/cc-app since you last opened CC")
        #expect(posted.last?.place == .room(ccApp))
        #expect(posted.last?.kind == nil)

        // Once: the next refresh notifies none of them, the summary's two included.
        rig.now = Self.start + 3_700
        await rig.receive(view(lists))
        #expect(rig.center.posted.count == 6)
    }

    @Test func aBurstAfterTheLaunchIsCappedTooWithASummaryThatSaysNoMoreThanHowMany() async {
        let rig = Rig(boards: [ccApp])
        await rig.receive(view(Lists(requests: ["REQ-1"])))
        rig.now = Self.start + 60
        await rig.receive(view(Lists(requests: (1...8).reversed().map { "REQ-\($0)" })))
        #expect(rig.center.posted.count == 6)
        #expect(rig.center.posted.last?.line == "2 more on pow/cc-app")
    }

    @Test func aLaunchWithFiveOrFewerNewItemsNotifiesEachAndNoSummary() async {
        let store = NotificationLedgerMemory()
        let rig = Rig(boards: [ccApp], store: store)
        await rig.receive(view(Lists(requests: ["REQ-1"])))
        rig.notifier.stop()
        rig.now = Self.start + 3_600
        rig.model.received(view(Lists(requests: ["REQ-2", "REQ-1"], inReview: ["CC-9"])))
        rig.launch()
        await rig.notifier.settled()
        #expect(rig.center.posted.map(\.id) == [
            "request|pow/cc-app|REQ-2", "hand-in|pow/cc-app|CC-9|\(Int((Self.start + 3_600).timeIntervalSince1970))",
        ])
    }

    @Test func eachListsFirstReadIsSilentOnItsOwnAsAReadCanBringOneListBeforeTheOther() async {
        let rig = Rig(boards: [ccApp])
        // The tasks were read, and the pending requests not yet: a full read that stopped between them.
        var first = view(Lists(inReview: ["CC-4"]))
        first.requests = nil
        await rig.receive(first)
        #expect(rig.ledger?.boards["pow/cc-app"]?.requests == nil)
        rig.now = Self.start + 60
        await rig.receive(view(Lists(requests: ["REQ-2", "REQ-1"], inReview: ["CC-4"])))
        #expect(rig.center.posted.isEmpty)
        rig.now = Self.start + 120
        await rig.receive(view(Lists(requests: ["REQ-3", "REQ-2", "REQ-1"], inReview: ["CC-4"])))
        #expect(rig.center.posted.map(\.id) == ["request|pow/cc-app|REQ-3"])
    }

    // MARK: - The capped lists

    @Test func aRequestOrAHandInBeyondTheListsRowsStillNotifiesOnce() async {
        let rig = Rig(boards: [ccApp])
        var lists = Lists(requests: (1...60).map { "REQ-\($0)" }, inReview: (1...60).map { "CC-\($0)" })
        await rig.receive(view(lists))
        // One new request and one hand-in, each among the ids the lists left out, not their rows.
        lists.requests.insert("REQ-100", at: 30)
        lists.inReview.insert("CC-100", at: 45)
        rig.now = Self.start + 60
        await rig.receive(view(lists))
        #expect(rig.center.posted.map(\.line) == ["Access request on pow/cc-app · REQ-100", "CC-100 is in review"])
        rig.now = Self.start + 120
        await rig.receive(view(lists))
        #expect(rig.center.posted.count == 2)
    }

    @Test func noItemTheListsNameIsHiddenByTheirCapsUpToTheIdsTheyCarry() async {
        // As many as the core's lists name: 20 rows of requests and 100 ids, 30 rows of tasks
        // In Review and 100 ids. A new item at any place among them notifies.
        for place in [0, 19, 20, 60, 119] {
            let rig = Rig(boards: [ccApp])
            var lists = Lists(requests: (1...119).map { "REQ-\($0)" }, rows: 20)
            await rig.receive(view(lists))
            lists.requests.insert("REQ-NEW", at: place)
            rig.now = Self.start + 60
            await rig.receive(view(lists))
            #expect(rig.center.posted.map(\.id) == ["request|pow/cc-app|REQ-NEW"], "at \(place)")
        }
        for place in [0, 29, 30, 129] {
            let rig = Rig(boards: [ccApp])
            var lists = Lists(inReview: (1...129).map { "CC-\($0)" }, rows: 30)
            await rig.receive(view(lists))
            lists.inReview.insert("CC-NEW", at: place)
            rig.now = Self.start + 60
            await rig.receive(view(lists))
            #expect(rig.center.posted.map(\.id).first?.hasPrefix("hand-in|pow/cc-app|CC-NEW|") == true, "at \(place)")
        }
    }

    @Test func anItemMissingFromAListThatNamesEveryRowIsGoneAndFromOneThatDoesNotIsKept() async {
        let rig = Rig(boards: [ccApp])
        // 125 requests: 20 rows, 100 ids, and 5 named by a count only.
        var lists = Lists(requests: (1...125).map { "REQ-\($0)" })
        await rig.receive(view(lists))
        #expect(rig.ledger?.boards["pow/cc-app"]?.requests?.count == 120)
        // REQ-1 drops out of what the list names: it may lie beyond, so it is kept. REQ-121,
        // which no read could name until now, comes into what the list names: past the ids a
        // list carries, an item is told new as it comes into them (the edge PROTOCOL.md states).
        lists.requests = (2...125).map { "REQ-\($0)" } + ["REQ-1"]
        rig.now = Self.start + 60
        await rig.receive(view(lists))
        #expect(rig.ledger?.boards["pow/cc-app"]?.requests?["REQ-1"] != nil)
        #expect(rig.center.posted.map(\.id) == ["request|pow/cc-app|REQ-121"])
        // REQ-1 comes back among the rows: not new.
        lists.requests = ["REQ-1"] + (2...125).map { "REQ-\($0)" }
        await rig.receive(view(lists))
        #expect(rig.center.posted.count == 1)
        // Every request decided but two: the list names every row, and the rest are forgotten.
        lists.requests = ["REQ-1", "REQ-2"]
        await rig.receive(view(lists))
        #expect(rig.ledger?.boards["pow/cc-app"]?.requests?.keys.sorted() == ["REQ-1", "REQ-2"])
        // Kept while unnamed for 30 days at most, so the file stays small.
        lists = Lists(requests: (1...125).map { "REQ-\($0)" })
        await rig.receive(view(lists))
        lists.requests = (2...125).map { "REQ-\($0)" } + ["REQ-1"]
        rig.now = Self.start + 31 * 24 * 3_600
        await rig.receive(view(lists))
        #expect(rig.ledger?.boards["pow/cc-app"]?.requests?["REQ-1"] == nil)
    }

    // MARK: - Grants

    @Test func aGrantIsScheduledFifteenMinutesBeforeItsEarliestExpiryZonesIncluded() async {
        let rig = Rig(boards: [ccApp])
        await rig.receive(view(Lists(inProgress: [("CC-2", granted(in: 8 * 3_600, zones: [2 * 3_600, 9 * 3_600]))])))
        let scheduled = rig.center.pending["grant|pow/cc-app|CC-2"]
        #expect(scheduled?.at == Self.start + 2 * 3_600 - 15 * 60)
        #expect(scheduled?.notification.line == "Grant ends in 15 minutes · CC-2 · Title of CC-2")
        #expect(scheduled?.notification.place == .task(ccApp, "CC-2"))
        // Keyed by the end it announces: the zone's.
        #expect(rig.ledger?.boards["pow/cc-app"]?.grants["CC-2"]?.expires == Self.iso(Self.start + 2 * 3_600))
        #expect(rig.center.posted.isEmpty)
    }

    @Test func anExpiryAlreadyCloseNotifiesOnceAtOnceAndOneAlreadyPastNever() async {
        let rig = Rig(boards: [ccApp])
        let lists = Lists(inProgress: [("CC-2", granted(in: 7 * 60)), ("CC-3", granted(in: -60)), ("CC-6", granted(in: 15 * 60))])
        await rig.receive(view(lists))
        #expect(rig.center.posted.map(\.line) == ["Grant ends in 7 minutes · CC-2 · Title of CC-2", "Grant ends in 15 minutes · CC-6 · Title of CC-6"])
        #expect(rig.center.scheduled.isEmpty)
        rig.now = Self.start + 60
        await rig.receive(view(lists))
        rig.now = Self.start + 3_600
        await rig.receive(view(lists))
        #expect(rig.center.posted.count == 2)
        #expect(rig.ledger?.boards["pow/cc-app"]?.grants["CC-3"] == nil)
    }

    @Test func theMinutesLeftAreToTheNearestMinuteAndOneAtLeast() async {
        let rig = Rig(boards: [ccApp])
        rig.now = Self.start + 0.6
        // Set to end in 10 minutes, with the board's milliseconds; and in 20 seconds.
        await rig.receive(view(Lists(inProgress: [("CC-2", granted(in: 600.4)), ("CC-3", granted(in: 20))])))
        #expect(rig.center.posted.map(\.title) == ["Grant ends in 10 minutes", "Grant ends in 1 minute"])
    }

    @Test func aRenewedGrantMovesItsNotificationAndATaskThatLeavesInProgressTakesItBack() async {
        let rig = Rig(boards: [ccApp])
        var lists = Lists(inProgress: [("CC-2", granted(in: 8 * 3_600)), ("CC-3", granted(in: 3 * 3_600))])
        await rig.receive(view(lists))
        #expect(rig.center.pending.count == 2)

        // Renewed: a new expiry, the same identifier, at the new time.
        lists.inProgress[0] = ("CC-2", granted(in: 16 * 3_600))
        rig.now = Self.start + 60
        await rig.receive(view(lists))
        #expect(rig.center.pending["grant|pow/cc-app|CC-2"]?.at == Self.start + 16 * 3_600 - 15 * 60)
        #expect(rig.center.cancelled.isEmpty)

        // CC-3 is handed in: it leaves In Progress, and its notification is taken back.
        lists.inProgress.remove(at: 1)
        rig.now = Self.start + 120
        await rig.receive(view(lists))
        #expect(rig.center.cancelled == ["grant|pow/cc-app|CC-3"])
        #expect(rig.center.pending.keys.sorted() == ["grant|pow/cc-app|CC-2"])

        // Its grant revoked: taken back too. One not read yet changes nothing.
        lists.inProgress = [("CC-2", .unread)]
        await rig.receive(view(lists))
        #expect(rig.center.pending.count == 1)
        lists.inProgress = [("CC-2", .noGrant)]
        await rig.receive(view(lists))
        #expect(rig.center.pending.isEmpty)
    }

    @Test func aGrantRenewedToAnExpiryAlreadyCloseIsTakenBackThenPostedAtOnce() async {
        let rig = Rig(boards: [ccApp])
        var lists = Lists(inProgress: [("CC-2", granted(in: 3 * 3_600))])
        await rig.receive(view(lists))
        lists.inProgress = [("CC-2", granted(in: 10 * 60))]
        rig.now = Self.start + 60
        await rig.receive(view(lists))
        #expect(rig.center.cancelled == ["grant|pow/cc-app|CC-2"])
        #expect(rig.center.posted.map(\.title) == ["Grant ends in 9 minutes"])
        #expect(rig.center.pending.isEmpty)
    }

    @Test func aTaskBeyondTheListsRowsKeepsItsScheduledGrantWhileTheListNamesIt() async {
        let rig = Rig(boards: [ccApp])
        var lists = Lists(inProgress: [("CC-2", granted(in: 3 * 3_600))] + (10...40).map { ("CC-\($0)", BoardView.Grant.noGrant) }, rows: 30)
        await rig.receive(view(lists))
        // Thirty tasks updated since: CC-2 is now among the ids the list left out.
        lists.inProgress = (10...40).map { ("CC-\($0)", BoardView.Grant.noGrant) } + [("CC-2", granted(in: 3 * 3_600))]
        rig.now = Self.start + 60
        await rig.receive(view(lists))
        #expect(rig.center.cancelled.isEmpty)
        #expect(rig.center.pending.keys.sorted() == ["grant|pow/cc-app|CC-2"])
    }

    @Test func atALaunchAGrantStillToShowIsHandedToTheCenterAgainAndOnlyThen() async {
        let store = NotificationLedgerMemory()
        let rig = Rig(boards: [ccApp], store: store)
        let lists = Lists(inProgress: [("CC-2", granted(in: 3 * 3_600))])
        await rig.receive(view(lists))
        await rig.receive(view(lists))
        #expect(rig.center.scheduled.count == 1)
        rig.launch()
        await rig.notifier.settled()
        #expect(rig.center.scheduled.count == 2)
        #expect(rig.center.scheduled.last?.at == Self.start + 3 * 3_600 - 15 * 60)
        #expect(rig.center.posted.isEmpty)
    }

    @Test func aZoneAddedThatEndsSoonerMovesTheGrantsNotificationUnderTheSameIdentifier() async {
        let rig = Rig(boards: [ccApp])
        // The grant ends at 18:00: its notification at 17:45.
        var lists = Lists(inProgress: [("CC-2", granted(in: 8 * 3_600))])
        await rig.receive(view(lists))
        #expect(rig.center.pending["grant|pow/cc-app|CC-2"]?.at == Self.start + 8 * 3_600 - 15 * 60)
        // An approval adds a zone that ends at 12:00: the notification moves to 11:45.
        rig.now = Self.start + 60
        lists.inProgress = [("CC-2", granted(in: 8 * 3_600, zones: [2 * 3_600]))]
        await rig.receive(view(lists))
        #expect(rig.center.pending.keys.sorted() == ["grant|pow/cc-app|CC-2"])
        #expect(rig.center.pending["grant|pow/cc-app|CC-2"]?.at == Self.start + 2 * 3_600 - 15 * 60)
        #expect(rig.center.cancelled.isEmpty)
        #expect(rig.center.posted.isEmpty)
    }

    @Test func aZoneRenewedMovesItsNotificationToTheNewEndAndNoneShowsAtTheOldOne() async {
        let rig = Rig(boards: [ccApp])
        // The schema zone ends at 12:00: its notification at 11:45.
        var lists = Lists(inProgress: [("CC-2", granted(in: 8 * 3_600, zones: [2 * 3_600]))])
        await rig.receive(view(lists))
        #expect(rig.center.pending["grant|pow/cc-app|CC-2"]?.at == Self.start + 2 * 3_600 - 15 * 60)
        // Renewed to 16:00: the notification moves to 15:45.
        rig.now = Self.start + 60
        lists.inProgress = [("CC-2", granted(in: 8 * 3_600, zones: [6 * 3_600]))]
        await rig.receive(view(lists))
        #expect(rig.center.pending["grant|pow/cc-app|CC-2"]?.at == Self.start + 6 * 3_600 - 15 * 60)
        // 11:45 comes and goes: nothing shows, and the one at 15:45 stays.
        rig.now = Self.start + 2 * 3_600 - 15 * 60 + 1
        rig.notifier.decide()
        await rig.notifier.settled()
        #expect(rig.center.posted.isEmpty)
        #expect(rig.center.pending["grant|pow/cc-app|CC-2"]?.at == Self.start + 6 * 3_600 - 15 * 60)
        #expect(rig.center.scheduled.count == 2)
    }

    @Test func aZoneThatEndedStopsNothingTheEarliestEndStillAheadIsTheOneScheduled() async {
        let rig = Rig(boards: [ccApp])
        // CC-2: the schema zone ended an hour ago, the core zone ends in 3 hours, the grant in 8.
        // CC-3: its grant ended a minute ago, and a zone of it would end in an hour, which no
        // zone does after its grant.
        let lists = Lists(inProgress: [
            ("CC-2", granted(in: 8 * 3_600, zones: [-3_600, 3 * 3_600])), ("CC-3", granted(in: -60, zones: [3_600])),
        ])
        await rig.receive(view(lists))
        #expect(rig.center.pending.keys.sorted() == ["grant|pow/cc-app|CC-2"])
        #expect(rig.center.pending["grant|pow/cc-app|CC-2"]?.at == Self.start + 3 * 3_600 - 15 * 60)
        #expect(rig.ledger?.boards["pow/cc-app"]?.grants["CC-2"]?.expires == Self.iso(Self.start + 3 * 3_600))
        #expect(rig.ledger?.boards["pow/cc-app"]?.grants["CC-3"] == nil)
        // The core zone's notification showed and its end passed: the grant's own end has one of its own.
        rig.now = Self.start + 3 * 3_600 + 60
        rig.notifier.decide()
        await rig.notifier.settled()
        #expect(rig.center.pending["grant|pow/cc-app|CC-2"]?.at == Self.start + 8 * 3_600 - 15 * 60)
        #expect(rig.center.posted.isEmpty)
        // Every expiry passed: nothing more, and it is forgotten.
        rig.now = Self.start + 8 * 3_600 + 60
        rig.notifier.decide()
        await rig.notifier.settled()
        #expect(rig.center.posted.isEmpty)
        #expect(rig.center.scheduled.count == 2)
        #expect(rig.ledger?.boards["pow/cc-app"]?.grants["CC-2"] == nil)
    }

    @Test func atALaunchAGrantWhoseEndMovedWhileCCWasClosedIsScheduledAtTheNewEnd() async {
        let store = NotificationLedgerMemory()
        let rig = Rig(boards: [ccApp], store: store)
        await rig.receive(view(Lists(inProgress: [("CC-2", granted(in: 8 * 3_600))])))
        rig.notifier.stop()
        // While CC was closed: a zone that ends sooner.
        rig.now = Self.start + 60
        rig.model.received(view(Lists(inProgress: [("CC-2", granted(in: 8 * 3_600, zones: [2 * 3_600]))])))
        rig.launch()
        await rig.notifier.settled()
        #expect(rig.center.scheduled.count == 2)
        #expect(rig.center.scheduled.last?.at == Self.start + 2 * 3_600 - 15 * 60)
        #expect(rig.ledger?.boards["pow/cc-app"]?.grants["CC-2"]?.fires == Self.start + 2 * 3_600 - 15 * 60)
    }

    // MARK: - Settings

    @Test func turningAKindOffForABoardStopsItFromTheNextRefreshAndTurningItOnAgainBringsNoFlood() async {
        let rig = Rig(boards: [ccApp, commitcycle])
        var lists = Lists(requests: ["REQ-1"], inReview: ["CC-4"], inProgress: [("CC-2", granted(in: 3 * 3_600))])
        await rig.receive(view(lists))
        await rig.receive(view(lists, board: commitcycle))

        rig.notifier.set(.requests, on: false, for: ccApp)
        rig.notifier.set(.grants, on: false, for: ccApp)
        await rig.notifier.settled()
        // Its scheduled grant is taken back at once; the other board's stays.
        #expect(rig.center.cancelled == ["grant|pow/cc-app|CC-2"])
        #expect(rig.center.pending.keys.sorted() == ["grant|pow/commitcycle|CC-2"])

        // The next refresh: a request on each board, a hand-in on pow/cc-app.
        lists.requests = ["REQ-2", "REQ-1"]
        lists.inReview = ["CC-5", "CC-4"]
        rig.now = Self.start + 60
        await rig.receive(view(lists))
        await rig.receive(view(lists, board: commitcycle))
        #expect(rig.center.posted.map(\.id) == [
            "hand-in|pow/cc-app|CC-5|\(Int((Self.start + 60).timeIntervalSince1970))", "request|pow/commitcycle|REQ-2",
            "hand-in|pow/commitcycle|CC-5|\(Int((Self.start + 60).timeIntervalSince1970))",
        ])
        #expect(rig.settings.settings.isOn(.requests, for: ccApp) == false)
        #expect(rig.settings.settings.isOn(.requests, for: commitcycle))

        // On again: what came while it was off was recorded as seen, and does not notify.
        rig.notifier.set(.requests, on: true, for: ccApp)
        rig.notifier.set(.grants, on: true, for: ccApp)
        await rig.notifier.settled()
        #expect(rig.center.posted.count == 3)
        // The grant, still ahead, is scheduled again.
        #expect(rig.center.pending.keys.sorted() == ["grant|pow/cc-app|CC-2", "grant|pow/commitcycle|CC-2"])
    }

    @Test func turningHandInsOffForABoardStopsThemFromTheNextRefreshAndTurningThemOnAgainBringsNoFlood() async {
        let rig = Rig(boards: [ccApp, commitcycle])
        var lists = Lists(requests: ["REQ-1"], inReview: ["CC-4"])
        await rig.receive(view(lists))
        await rig.receive(view(lists, board: commitcycle))
        rig.notifier.set(.handIns, on: false, for: ccApp)
        await rig.notifier.settled()

        // The next refresh: a request and a hand-in on each board.
        lists.requests = ["REQ-2", "REQ-1"]
        lists.inReview = ["CC-5", "CC-4"]
        rig.now = Self.start + 60
        await rig.receive(view(lists))
        await rig.receive(view(lists, board: commitcycle))
        let since = Int((Self.start + 60).timeIntervalSince1970)
        #expect(rig.center.posted.map(\.id) == [
            "request|pow/cc-app|REQ-2", "request|pow/commitcycle|REQ-2", "hand-in|pow/commitcycle|CC-5|\(since)",
        ])

        // On again: CC-5, handed in while it was off, was recorded as seen, and does not notify.
        rig.notifier.set(.handIns, on: true, for: ccApp)
        await rig.notifier.settled()
        rig.now = Self.start + 120
        await rig.receive(view(lists))
        #expect(rig.center.posted.count == 3)
        // The next hand-in does.
        lists.inReview = ["CC-6", "CC-5", "CC-4"]
        rig.now = Self.start + 180
        await rig.receive(view(lists))
        #expect(rig.center.posted.last?.id == "hand-in|pow/cc-app|CC-6|\(Int((Self.start + 180).timeIntervalSince1970))")
    }

    @Test func twoBoardsBurstingInTheSameReadAreEachCappedAtFiveWithASummaryOfTheirOwn() async {
        let store = NotificationLedgerMemory()
        let rig = Rig(boards: [ccApp, commitcycle], store: store)
        await rig.receive(view(Lists(requests: ["REQ-1"], inReview: ["CC-1"])))
        await rig.receive(view(Lists(requests: ["REQ-1"], inReview: ["CC-1"]), board: commitcycle))
        rig.notifier.stop()

        // While CC was closed: seven requests on pow/cc-app; four requests and four hand-ins on
        // pow/commitcycle. The launch decides on both boards' views at once.
        rig.now = Self.start + 3_600
        rig.model.received(view(Lists(requests: (1...8).reversed().map { "REQ-\($0)" }, inReview: ["CC-1"])))
        rig.model.received(view(
            Lists(requests: (1...5).reversed().map { "REQ-\($0)" }, inReview: (1...5).reversed().map { "CC-\($0)" }), board: commitcycle))
        rig.launch()
        await rig.notifier.settled()

        let posted = rig.center.posted
        #expect(posted.map(\.board) == Array(repeating: ccApp, count: 6) + Array(repeating: commitcycle, count: 6))
        let app = posted.filter { $0.board == ccApp }
        #expect(app.prefix(5).map(\.id) == (4...8).reversed().map { "request|pow/cc-app|REQ-\($0)" })
        #expect(app.last?.line == "2 more on pow/cc-app since you last opened CC")
        #expect(app.last?.place == .room(ccApp))
        let other = posted.filter { $0.board == commitcycle }
        #expect(other.prefix(5).map(\.kind) == [.requests, .requests, .requests, .requests, .handIns])
        #expect(other.last?.line == "3 more on pow/commitcycle since you last opened CC")
        #expect(other.last?.place == .room(commitcycle))
    }

    @Test func aLedgerFileThatCannotBeReadAtALaunchMakesTheNextReadAFirstReadThatNotifiesNothing() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cc-ledger-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = NotificationLedgerFile(url: folder.appendingPathComponent("notifications.json"))
        let rig = Rig(boards: [ccApp], store: file)
        await rig.receive(view(Lists(requests: ["REQ-1"], inReview: ["CC-4"])))
        rig.notifier.stop()

        // The file is damaged while CC is closed, and new items come.
        try Data("{\"version\":1,\"boards\":".utf8).write(to: file.url)
        rig.now = Self.start + 3_600
        let lists = Lists(requests: ["REQ-3", "REQ-2", "REQ-1"], inReview: ["CC-6", "CC-5", "CC-4"])
        rig.model.received(view(lists))
        rig.launch()
        await rig.notifier.settled()
        // What it finds is seen, and notifies nothing: never a flood of old items.
        #expect(rig.center.posted.isEmpty)
        // The file is written again, whole, and reads back.
        #expect(file.load()?.boards["pow/cc-app"]?.requests?.keys.sorted() == ["REQ-1", "REQ-2", "REQ-3"])
        // What comes next notifies, once.
        rig.now = Self.start + 3_660
        await rig.receive(view(Lists(requests: ["REQ-4", "REQ-3", "REQ-2", "REQ-1"], inReview: ["CC-6", "CC-5", "CC-4"])))
        #expect(rig.center.posted.map(\.id) == ["request|pow/cc-app|REQ-4"])
    }

    @Test func theSettingsAreKeptInTheAppsDefaultsUnderOneKeyOnlyOnceAKindIsOff() throws {
        let suite = "cc-notifications-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = NotificationSettingsStore(defaults: defaults)
        #expect(store.settings == NotificationSettings())
        #expect(defaults.object(forKey: AppDefaults.notifications) == nil)
        var settings = store.settings
        settings.set(.handIns, on: false, for: ccApp)
        store.settings = settings
        #expect(NotificationSettingsStore(defaults: defaults).settings.isOn(.handIns, for: ccApp) == false)
        #expect(NotificationSettingsStore(defaults: defaults).settings.isOn(.requests, for: ccApp))
        #expect(AppDefaults.owned.contains(AppDefaults.notifications))
        settings.set(.handIns, on: true, for: ccApp)
        store.settings = settings
        #expect(defaults.object(forKey: AppDefaults.notifications) == nil)
    }

    @Test func aBoardUnpairedIsForgottenAndPairedAgainItsNextReadIsAFirstRead() async {
        let settings = NotificationSettingsStore(holding: NotificationSettings(off: [ccApp: Self.cc7.union([.handIns])]))
        let rig = Rig(boards: [ccApp], settings: settings)
        let lists = Lists(requests: ["REQ-1"], inProgress: [("CC-2", granted(in: 3 * 3_600))])
        await rig.receive(view(lists))
        // While it is paired, a click opens a notification's page; never another place.
        #expect(rig.notifier.opens(.task(ccApp, "CC-2")) == .task(ccApp, "CC-2"))
        #expect(rig.notifier.opens(.requests(ccApp)) == .requests(ccApp))
        #expect(rig.notifier.opens(.zones(ccApp)) == nil)
        #expect(rig.notifier.opens(.githubLink(GitHubLink(board: ccApp, repository: "pow/cc-app", target: .pullRequest(7))!)) == nil)
        // Unpaired: the Keychain lists it no more, and the core drops it.
        rig.model.paired([])
        rig.model.removed("pow/cc-app")
        await rig.notifier.settled()
        #expect(rig.ledger?.boards["pow/cc-app"] == nil)
        #expect(rig.center.cancelled == ["grant|pow/cc-app|CC-2"])
        // Its notifications leave Notification Center, shown or still to show.
        #expect(rig.center.removed == [ccApp])
        #expect(rig.center.pending.isEmpty)
        // A click on one left in a banner opens nothing.
        #expect(rig.notifier.opens(.task(ccApp, "CC-2")) == nil)
        #expect(rig.notifier.opens(.room(ccApp)) == nil)
        // Its settings are the person's, and are kept.
        #expect(rig.settings.settings.isOn(.handIns, for: ccApp) == false)
        rig.model.paired([ccApp])
        await rig.receive(view(Lists(requests: ["REQ-2", "REQ-1"])))
        #expect(rig.center.posted.isEmpty)
        #expect(rig.notifier.opens(.room(ccApp)) == .room(ccApp))
    }

    // MARK: - Asking

    @Test func thePersonIsAskedOnceAtTheFirstNotificationAndNeverWhileTheAppMayNotAsk() async {
        let center = RecordingNotificationCenter(authorization: .notDetermined)
        let rig = Rig(boards: [ccApp], center: center)
        rig.mayAsk = false
        await rig.receive(view(Lists(requests: ["REQ-1"])))
        // Nothing to show at the first read, and a grant ahead while the onboarding is open: not asked.
        await rig.receive(view(Lists(requests: ["REQ-1"], inProgress: [("CC-2", granted(in: 3 * 3_600))])))
        #expect(center.asks == 0)
        rig.mayAsk = true
        rig.now = Self.start + 60
        await rig.receive(view(Lists(requests: ["REQ-2", "REQ-1"], inProgress: [("CC-2", granted(in: 3 * 3_600))])))
        #expect(center.asks == 1)
        #expect(center.posted.map(\.id) == ["request|pow/cc-app|REQ-2"])
        #expect(rig.notifier.authorization == .allowed)
        rig.now = Self.start + 120
        await rig.receive(view(Lists(requests: ["REQ-3", "REQ-2", "REQ-1"])))
        #expect(center.asks == 1)
    }

    @Test func turningAKindOnAsksIfMacOSHasNotAskedYet() async {
        let center = RecordingNotificationCenter(authorization: .notDetermined, answer: .denied)
        let settings = NotificationSettingsStore(holding: NotificationSettings(off: [ccApp: Self.cc7.union([.grants])]))
        let rig = Rig(boards: [ccApp], center: center, settings: settings)
        rig.notifier.set(.grants, on: true, for: ccApp)
        await rig.notifier.settled()
        #expect(center.asks == 1)
        #expect(rig.notifier.authorization == .denied)
        #expect(rig.notifier.screen.denied?.text == "Notifications are off for CC in System Settings")
    }

    @Test func turningAKindOnAsksNothingWhileTheAppMayNotAsk() async {
        let center = RecordingNotificationCenter(authorization: .notDetermined)
        let settings = NotificationSettingsStore(holding: NotificationSettings(off: [ccApp: Self.cc7.union([.grants])]))
        let rig = Rig(boards: [ccApp], center: center, settings: settings)
        // The onboarding is open.
        rig.mayAsk = false
        rig.notifier.set(.grants, on: true, for: ccApp)
        await rig.notifier.settled()
        #expect(center.asks == 0)
        #expect(rig.settings.settings.isOn(.grants, for: ccApp))
        // It closed: the next kind turned on asks.
        rig.mayAsk = true
        rig.notifier.set(.grants, on: false, for: ccApp)
        rig.notifier.set(.grants, on: true, for: ccApp)
        await rig.notifier.settled()
        #expect(center.asks == 1)
    }

    @Test func nothingWaitsOnThePersonsAnswerButWhatToPostAndThatAMinuteAtMost() async {
        let record = RecordingNotificationCenter(authorization: .notDetermined)
        let slow = SlowAskCenter(record)
        let rig = Rig(boards: [ccApp, commitcycle], center: record, through: slow)
        // The first read of each board: a grant ahead, which asks. The person leaves the prompt open.
        var lists = Lists(requests: ["REQ-1"], inProgress: [("CC-2", granted(in: 3 * 3_600))])
        rig.model.received(view(lists))
        rig.model.received(view(Lists(inProgress: [("CC-7", granted(in: 3 * 3_600))]), board: commitcycle))
        await rig.notifier.handed()
        #expect(record.pending.keys.sorted() == ["grant|pow/cc-app|CC-2", "grant|pow/commitcycle|CC-7"])

        // CC-2 is handed in and CC-3 granted, and a request comes: what to take back and to
        // schedule reaches the center at once; the request waits for the answer.
        rig.now = Self.start + 60
        lists.inProgress = [("CC-3", granted(in: 2 * 3_600))]
        lists.requests = ["REQ-2", "REQ-1"]
        rig.model.received(view(lists))
        await rig.notifier.handed()
        #expect(record.cancelled == ["grant|pow/cc-app|CC-2"])
        #expect(record.pending.keys.sorted() == ["grant|pow/cc-app|CC-3", "grant|pow/commitcycle|CC-7"])
        #expect(record.posted.isEmpty)

        // pow/commitcycle is unpaired: taken back at once too.
        rig.model.paired([ccApp])
        await rig.notifier.handed()
        #expect(record.cancelled == ["grant|pow/cc-app|CC-2", "grant|pow/commitcycle|CC-7"])
        #expect(record.removed == [commitcycle])

        rig.now = Self.start + 100
        lists.requests = ["REQ-3", "REQ-2", "REQ-1"]
        rig.model.received(view(lists))
        await rig.notifier.handed()
        #expect(record.posted.isEmpty)
        #expect(record.asks == 0)

        // The person allows it at 130 seconds: REQ-2 waited 70 and is stale, so dropped; REQ-3
        // waited 30, and is posted. The grant still to show, which macOS refused before, is
        // handed again.
        rig.now = Self.start + 130
        slow.answer()
        await rig.notifier.settled()
        #expect(record.asks == 1)
        #expect(rig.notifier.authorization == .allowed)
        #expect(record.posted.map(\.id) == ["request|pow/cc-app|REQ-3"])
        #expect(record.scheduled.map(\.notification.id) == [
            "grant|pow/cc-app|CC-2", "grant|pow/commitcycle|CC-7", "grant|pow/cc-app|CC-3", "grant|pow/cc-app|CC-3",
        ])
        // Asked once: the next notification goes straight to the center.
        rig.now = Self.start + 160
        lists.requests = ["REQ-4", "REQ-3", "REQ-2", "REQ-1"]
        await rig.receive(view(lists))
        #expect(record.posted.map(\.id) == ["request|pow/cc-app|REQ-3", "request|pow/cc-app|REQ-4"])
        #expect(record.asks == 1)
    }

    @Test func notificationsAllowedInSystemSettingsLaterGetTheGrantsStillToShowAgain() async {
        let center = RecordingNotificationCenter(authorization: .denied)
        let rig = Rig(boards: [ccApp], center: center)
        await rig.notifier.refreshAuthorization()
        await rig.receive(view(Lists(inProgress: [("CC-2", granted(in: 3 * 3_600))])))
        #expect(center.scheduled.count == 1)
        // Back from System Settings, with notifications allowed: macOS refused the one it was
        // handed, so it is handed again.
        center.set(.allowed)
        await rig.notifier.refreshAuthorization()
        await rig.notifier.settled()
        #expect(rig.notifier.authorization == .allowed)
        #expect(center.scheduled.count == 2)
        #expect(center.scheduled.last?.at == Self.start + 3 * 3_600 - 15 * 60)
        // Read again, unchanged: nothing more.
        await rig.notifier.refreshAuthorization()
        await rig.notifier.settled()
        #expect(center.scheduled.count == 2)
    }

    // MARK: - What a notification carries

    @Test func aNotificationCarriesIdsTitlesBoardNamesAndTimesOnlyAndItsPlaceAsPlainStrings() async {
        let rig = Rig(boards: [ccApp])
        await rig.receive(view(Lists(requests: ["REQ-1"], inReview: ["CC-4"])))
        rig.now = Self.start + 60
        await rig.receive(view(Lists(requests: ["REQ-2", "REQ-1"], inReview: ["CC-5", "CC-4"], inProgress: [("CC-2", granted(in: 5 * 60))])))
        let posted = rig.center.posted
        #expect(posted.count == 3)
        for notification in posted {
            for text in [notification.title, notification.subtitle ?? "", notification.body, notification.id] {
                #expect(!text.contains("SECRET-REASON") && !text.contains("ccm_") && !text.contains("agent@example.com"), "\(text)")
            }
            #expect(NotificationPayload.place(notification.payload) == notification.place)
            #expect(Set(notification.payload.keys).isSubset(of: ["board", "kind", "id"]))
        }
        #expect(posted.map(\.payload) == [
            ["board": "pow/cc-app", "kind": "requests"],
            ["board": "pow/cc-app", "kind": "task", "id": "CC-5"],
            ["board": "pow/cc-app", "kind": "task", "id": "CC-2"],
        ])
        // The ledger holds ids and times only.
        let ledger = rig.ledger
        #expect(ledger?.boards.keys.sorted() == ["pow/cc-app"])
        let text = String(describing: ledger)
        #expect(!text.contains("Title of") && !text.contains("SECRET-REASON") && !text.contains("schema"))
    }

    @Test func thePayloadOpensOnlyATaskTheRequestsOrTheRoomAndNeverTheConsole() {
        #expect(NotificationPayload.strings(.zones(ccApp)) == nil)
        #expect(NotificationPayload.strings(.githubLink(GitHubLink(board: ccApp, repository: "pow/cc-app", target: .pullRequest(7))!)) == nil)
        #expect(NotificationPayload.place(["board": "pow/cc-app", "kind": "console"]) == nil)
        #expect(NotificationPayload.place(["board": "not a board", "kind": "room"]) == nil)
        #expect(NotificationPayload.place(["board": "pow/cc-app", "kind": "task"]) == nil)
        #expect(NotificationPayload.place(["board": "pow/cc-app", "kind": "room"]) == .room(ccApp))
        let userInfo: [AnyHashable: Any] = ["board": "pow/cc-app", "kind": "task", "id": "CC-4", 7: "x", "n": 3]
        #expect(NotificationPayload.strings(userInfo) == ["board": "pow/cc-app", "kind": "task", "id": "CC-4"])
    }

    // MARK: - The file

    @Test func theLedgerFileReadsBackWhatItKeptAndOneItCannotReadIsNone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cc-ledger-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = NotificationLedgerFile(url: folder.appendingPathComponent("com.commitcycle.mac/notifications.json"))
        #expect(file.load() == nil)
        let ledger = NotificationLedger(boards: [
            "pow/cc-app": NotificationLedger.Board(
                requests: ["REQ-1": Self.start], inReview: ["CC-4": Self.start + 1],
                grants: ["CC-2": NotificationLedger.Grant(expires: "2026-12-12T18:00:00.000Z", fires: Self.start + 2)]),
        ])
        try file.save(ledger)
        #expect(file.load() == ledger)
        let text = try String(contentsOf: file.url, encoding: .utf8)
        #expect(text.contains("\"REQ-1\"") && text.contains("\"in_review\""))
        try Data("{not json".utf8).write(to: file.url)
        #expect(file.load() == nil)
        try Data(#"{"version":2,"boards":{}}"#.utf8).write(to: file.url)
        #expect(file.load() == nil)
    }

    @Test func aRestartReadsTheFileTheLastRunWrote() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cc-ledger-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = NotificationLedgerFile(url: folder.appendingPathComponent("notifications.json"))
        let rig = Rig(boards: [ccApp], store: file)
        await rig.receive(view(Lists(requests: ["REQ-1"])))
        rig.now = Self.start + 60
        await rig.receive(view(Lists(requests: ["REQ-2", "REQ-1"])))
        #expect(rig.center.posted.count == 1)
        // Another run, on a file only: the same request again notifies nothing.
        let again = Rig(boards: [ccApp], center: rig.center, store: NotificationLedgerFile(url: file.url))
        again.now = Self.start + 120
        await again.receive(view(Lists(requests: ["REQ-2", "REQ-1"])))
        #expect(rig.center.posted.count == 1)
    }

    // MARK: - The window and the menu

    @Test func theWindowHasASwitchForEachKindPerBoardAllOnUntilTurnedOff() {
        let screen = NotificationsPresenter.screen(
            boards: [commitcycle, ccApp], settings: NotificationSettings(off: [ccApp: [.handIns]]), authorization: .allowed)
        #expect(screen.title == "Notifications")
        #expect(screen.denied == nil)
        #expect(screen.empty == nil)
        #expect(screen.boards.map(\.title) == ["pow/cc-app", "pow/commitcycle"])
        #expect(screen.boards[0].switches.map(\.label) == [
            "Access requests", "Hand-ins", "Grants about to end", "Questions", "Access decisions", "Tasks closed", "Tasks sent back",
            "Tasks paused", "Tasks canceled", "Grants expired",
        ])
        #expect(screen.boards[0].switches.map(\.kind) == NotificationKind.allCases)
        #expect(screen.boards[0].switches.map(\.isOn) == [true, false] + Array(repeating: true, count: 8))
        #expect(screen.boards[1].switches.map(\.isOn) == Array(repeating: true, count: 10))
        // In two groups, under their headings (CC-32), the questions among what needs you (CC-67).
        #expect(screen.boards[0].groups.map(\.title) == ["What needs you", "What happened"])
        #expect(screen.boards[0].groups.map { $0.switches.map(\.kind) } == [
            [.requests, .handIns, .grants, .questions], [.decided, .closed, .sentBack, .paused, .canceled, .expired],
        ])
        #expect(screen.boards[0].switches[1].voiceOver == "Hand-ins on pow/cc-app")
        #expect(screen.boards[0].switches[1].action == .set(.handIns, on: true, ccApp))
        #expect(screen.boards[0].switches[0].action == .set(.requests, on: false, ccApp))
        let denied = NotificationsPresenter.screen(boards: [], settings: NotificationSettings(), authorization: .denied)
        #expect(denied.denied == NotificationsDenied(
            text: "Notifications are off for CC in System Settings", button: "Open System Settings", action: .openSystemSettings))
        #expect(denied.empty != nil)
    }

    @Test func theWindowsModelSetsAKindThroughTheNotifierAndHandsOpenSystemSettingsToTheApp() async {
        let center = RecordingNotificationCenter(authorization: .denied)
        let rig = Rig(boards: [ccApp], center: center)
        var opened = 0
        let window = NotificationsWindowModel(notifier: rig.notifier) { opened += 1 }
        var changes = 0
        window.onChange = { changes += 1 }
        // Every kind on but grants expired, as CC-7's tests run.
        #expect(window.screen.boards.first?.switches.map(\.isOn) == Array(repeating: true, count: 9) + [false])
        let hand = window.screen.boards[0].switches[1]
        window.perform(hand.action)
        #expect(changes == 1)
        #expect(window.screen.boards.first?.switches.map(\.isOn) == [true, false] + Array(repeating: true, count: 7) + [false])
        #expect(rig.settings.settings.isOn(.handIns, for: ccApp) == false)
        // System Settings has them off: the window says so, and its button goes to the app.
        await rig.notifier.refreshAuthorization()
        #expect(changes == 2)
        let denied = window.screen.denied
        #expect(denied?.action == .openSystemSettings)
        if let denied { window.perform(denied.action) }
        #expect(opened == 1)
        #expect(rig.settings.settings.isOn(.requests, for: ccApp))
    }

    @Test func theMenuOpensTheNotificationsWindowAndSaysWhenSystemSettingsHasThemOff() {
        let context = StudioFixtures.model(StudioState()).context
        let state = StudioState(paired: [ccApp], core: .running(version: "0.1.0"))
        let menu = MenuPresenter.screen(state, keyed: [ccApp], context: context)
        #expect(menu.notifications == MenuRow(text: "Notifications…", voiceOver: "Notifications", action: .showNotifications))
        #expect(menu.notificationsOff == nil)
        let off = MenuPresenter.screen(state, keyed: [ccApp], context: context, notificationsDenied: true)
        #expect(off.notificationsOff == MenuRow(
            text: "Notifications are off · Open System Settings…",
            voiceOver: "Notifications are off for CC in System Settings. Open System Settings", action: .openNotificationSettings))
        #expect(StudioPresenter.thisMac(.running(version: "0.1.0")).notifications == "Notifications…")
    }
}

/// A notification center whose ask comes back only once the test answers, as macOS's prompt
/// waits for the person: in front of a center that records what it is handed.
final class SlowAskCenter: CCNotificationCenter, @unchecked Sendable {
    private let record: RecordingNotificationCenter
    private let lock = NSLock()
    private var answered = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ record: RecordingNotificationCenter) {
        self.record = record
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// The person answers: every ask under way comes back, and any after at once.
    func answer() {
        let asks = locked { () -> [CheckedContinuation<Void, Never>] in
            answered = true
            let asks = waiting
            waiting = []
            return asks
        }
        for ask in asks { ask.resume() }
    }

    func post(_ notification: CCNotification) { record.post(notification) }
    func schedule(_ notification: CCNotification, at date: Date) { record.schedule(notification, at: date) }
    func cancel(_ identifiers: [String]) { record.cancel(identifiers) }
    func removeAll(of board: BoardName) async { await record.removeAll(of: board) }
    func authorization() async -> NotificationAuthorization { await record.authorization() }

    func requestAuthorization() async -> Bool {
        await withCheckedContinuation { (ask: CheckedContinuation<Void, Never>) in
            let now = locked { () -> Bool in
                if answered { return true }
                waiting.append(ask)
                return false
            }
            if now { ask.resume() }
        }
        return await record.requestAuthorization()
    }
}
