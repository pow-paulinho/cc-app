import CCBoardView
import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// Notifications through the real core, against the stub board (CC-7): the app as it runs,
/// a core following the board with no window, the Studio's model it feeds, and a notifier
/// on that model with a clock the test sets, a ledger in a file and a notification center
/// that records what it is handed. Each app here is a launch: a new core, model and
/// notifier, on the same file. Every test starts processes, so they run one at a time.
@MainActor @Suite(.serialized) struct NotificationRealCoreTests {
    nonisolated static var canRun: Bool { Fixtures.realCore != nil && StubBoard.executable != nil }
    let board = BoardName(tenant: "pow", repo: "cc-app")!

    /// The notifier's clock, which the test sets.
    @MainActor final class Clock {
        var now = Date()
    }

    /// The app, launched: a core on the stub board's key, the board reader following it or
    /// reading it for an open window, the model it feeds and the notifier on that model.
    @MainActor final class App {
        let supervisor: CoreSupervisor
        let link: StudioLink
        let model: StudioModel
        let notifier: Notifier

        init(
            _ stub: StubBoard, center: RecordingNotificationCenter, ledger: URL, clock: Clock, window: Bool = false,
            settings: NotificationSettingsStore = NotificationSettingsStore()
        ) async throws {
            let credential = stub.credential
            supervisor = CoreSupervisor(
                executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
                boards: { [credential] })
            await supervisor.start()
            // The reader asks the core for its views every 200 ms: the core's own schedule
            // decides what the board is sent.
            link = StudioLink(
                reader: BoardViewPoller(core: supervisor, interval: .milliseconds(200), followInterval: .milliseconds(200)),
                handOvers: supervisor.handOvers)
            model = StudioModel(
                links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
                actions: link.actions(open: { _ in }, showPairing: {}, setAppearance: { _ in }),
                state: StudioState(paired: [BoardName(tenant: "pow", repo: "cc-app")!], core: .running(version: "0.1.0")))
            link.feed(model)
            notifier = Notifier(
                center: center, store: NotificationLedgerFile(url: ledger), settings: settings, clock: { clock.now })
            notifier.watch(model)
            // As the app does from launch: the menu shows every board, so the reader follows.
            await link.reader?.follow(true)
            if window { await link.events.opened() }
        }

        var view: BoardView.Snapshot? {
            model.state.views[BoardName(tenant: "pow", repo: "cc-app")!]?.view
        }

        /// Waits until the model holds a view of pow/cc-app that `done` holds of, and the
        /// notifier has handed the center what it decided on it.
        func until(within limit: Duration = .seconds(20), _ done: (BoardView.Snapshot) -> Bool) async throws {
            let deadline = ContinuousClock.now + limit
            while true {
                if let view, done(view) { break }
                try #require(ContinuousClock.now < deadline, "the view never got there: \(String(describing: view))")
                try await Task.sleep(for: .milliseconds(50))
            }
            await notifier.settled()
        }

        /// The app quits.
        func quit() async {
            notifier.stop()
            await link.reader?.follow(false)
            _ = supervisor.stopAndWait(timeout: .seconds(1))
        }
    }

    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    /// CC-7's kinds: every kind on but grants expired (CC-32), which would schedule beside the
    /// grants about to end that CC-7's test counts. CC-32's test turns it on.
    static var cc7: NotificationSettingsStore {
        NotificationSettingsStore(holding: NotificationSettings(off: [BoardName(tenant: "pow", repo: "cc-app")!: [.expired]]))
    }

    /// Whether the view's lists of requests and of tasks In Review were read.
    static func read(_ view: BoardView.Snapshot) -> Bool {
        view.status == .ok && view.requests != nil && view.inReview != nil
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func eachKindNotifiesOnceFromTheReadersViewsAndNeverAgainAcrossARestart() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let folder = try Fixtures.directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let ledger = folder.appendingPathComponent("com.commitcycle.mac/notifications.json")
        let center = RecordingNotificationCenter()
        let clock = Clock()

        // The first read: REQ-1 pending and CC-4 In Review are seen, and notify nothing.
        let first = try await App(stub, center: center, ledger: ledger, clock: clock, settings: Self.cc7)
        try await first.until { Self.read($0) }
        #expect(first.view?.requests?.rows.map(\.id) == ["REQ-1"])
        #expect(first.view?.inReview?.rows.map(\.id) == ["CC-4"])
        #expect(center.posted.isEmpty)
        let kept = NotificationLedgerFile(url: ledger).load()?.boards["pow/cc-app"]
        #expect(kept?.requests?.keys.sorted() == ["REQ-1"])
        #expect(kept?.inReview?.keys.sorted() == ["CC-4"])

        // On the board: a hand-in, a request, a grant already past, and one that ends in 10 minutes.
        clock.now = Date()
        try await stub.move(task: "CC-5", to: "In Review")
        try await stub.request("REQ-2", task: "CC-3", zone: "core")
        try await stub.grant("CC-3", expires: Self.iso(clock.now - 60))
        try await stub.grant("CC-2", expires: Self.iso(clock.now + 10 * 60))
        try await first.until(within: .seconds(60)) { view in
            let grants = Dictionary((view.inProgress?.rows ?? []).map { ($0.id, $0.grant) }, uniquingKeysWith: { earlier, _ in earlier })
            guard case .granted = grants["CC-3"], case .granted = grants["CC-2"] else { return false }
            return view.inReview?.rows.contains { $0.id == "CC-5" } == true && view.requests?.rows.contains { $0.id == "REQ-2" } == true
        }
        #expect(Set(center.posted.map(\.line)) == [
            "CC-5 is in review · The menu", "Access request on pow/cc-app · REQ-2: write to core",
            "Grant ends in 10 minutes · CC-2 · The core",
        ])
        #expect(center.posted.count == 3)
        #expect(Set(center.posted.map(\.place)) == [.task(board, "CC-5"), .requests(board), .task(board, "CC-2")])
        // CC-3's grant had passed: nothing, now or later.
        #expect(!center.posted.contains { $0.body.contains("CC-3") })
        #expect(center.scheduled.isEmpty)
        await first.quit()

        // A restart: the same items, read again from the start, notify nothing.
        center.clearRecord()
        clock.now = Date()
        let second = try await App(stub, center: center, ledger: ledger, clock: clock, settings: Self.cc7)
        try await second.until { Self.read($0) && $0.inReview?.rows.contains { $0.id == "CC-5" } == true }
        #expect(center.posted.isEmpty)
        await second.quit()

        // While the app is closed, seven requests: at the next launch five notify, then one
        // summary that opens the board's room.
        for number in 3...9 {
            try await stub.request("REQ-\(number)", task: "CC-3", zone: "core")
        }
        center.clearRecord()
        clock.now = Date()
        let third = try await App(stub, center: center, ledger: ledger, clock: clock, settings: Self.cc7)
        try await third.until { Self.read($0) && $0.requests?.rows.count == 9 }
        let posted = center.posted
        #expect(posted.count == 6)
        #expect(posted.prefix(5).allSatisfy { $0.kind == .requests && $0.place == .requests(board) })
        #expect(Set(posted.prefix(5).map(\.id)).isSubset(of: Set((3...9).map { "request|pow/cc-app|REQ-\($0)" })))
        #expect(posted.last?.line == "2 more on pow/cc-app since you last opened CC")
        #expect(posted.last?.place == .room(board))
        await third.quit()

        // And once: the launch after notifies none of them.
        center.clearRecord()
        let fourth = try await App(stub, center: center, ledger: ledger, clock: clock, settings: Self.cc7)
        try await fourth.until { Self.read($0) && $0.requests?.rows.count == 9 }
        #expect(center.posted.isEmpty)
        await fourth.quit()
        // The file holds ids and times only.
        let text = try String(contentsOf: ledger, encoding: .utf8)
        #expect(!text.contains("The menu") && !text.contains("It needs the zone") && !text.contains("ccm_"))
    }

    /// The reader's budget with notifications on (criterion 5): with nothing changing on the
    /// board, an app following it with no window, and another with the Studio's window open,
    /// each send the board fewer than 20 requests in the minute after the first. The notifier
    /// reads nothing: it only watches the model the reader feeds.
    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func withNotificationsOnTheReaderSendsEachBoardFewerThanTwentyRequestsAMinuteAfterTheFirst() async throws {
        let following = try await StubBoard.start()
        defer { following.stop() }
        let windowed = try await StubBoard.start()
        defer { windowed.stop() }
        let folder = try Fixtures.directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = Clock()
        let centers = [RecordingNotificationCenter(), RecordingNotificationCenter()]
        let apps = [
            try await App(following, center: centers[0], ledger: folder.appendingPathComponent("following.json"), clock: clock),
            try await App(windowed, center: centers[1], ledger: folder.appendingPathComponent("window.json"), clock: clock, window: true),
        ]
        for app in apps { try await app.until { Self.read($0) } }

        try await Task.sleep(for: .seconds(60))
        let atOne = [try await following.requests().count, try await windowed.requests().count]
        try await Task.sleep(for: .seconds(60))
        let atTwo = [try await following.requests().count, try await windowed.requests().count]
        for (index, name) in ["following, no window", "the window open"].enumerated() {
            let sent = atTwo[index] - atOne[index]
            #expect(sent < 20, "\(name): \(sent) requests in the second minute")
            // Notifications were on, and had nothing to say.
            #expect(NotificationLedgerFile(url: folder.appendingPathComponent(index == 0 ? "following.json" : "window.json")).load()?
                .boards["pow/cc-app"]?.requests?.keys.sorted() == ["REQ-1"])
            #expect(centers[index].posted.isEmpty)
        }
        // The window open reads the board in full every minute: it did read in that minute.
        #expect(atTwo[1] > atOne[1])
        #expect(try await following.requests().allSatisfy { $0.method == "GET" })
        #expect(try await windowed.requests().allSatisfy { $0.method == "GET" })
        for app in apps { await app.quit() }
    }
}
