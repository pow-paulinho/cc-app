import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// What happened (CC-32), through the real core against the stub board: the board writes its
/// own events as it words them (the rows of core/test/board/recorded/events-page.json), the
/// core reads them in the feed it follows, and the notifier announces each once, across a
/// launch. In NotificationRealCoreTests' suite, so that it runs alone, as every test that
/// starts processes does.
extension NotificationRealCoreTests {
    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func whatHappenedOnTheBoardIsAnnouncedOnceFromTheFeedTheReaderFollowsAndNeverAgainAcrossALaunch() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let folder = try Fixtures.directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let ledger = folder.appendingPathComponent("com.commitcycle.mac/notifications.json")
        let center = RecordingNotificationCenter()
        let clock = Clock()

        // The first read: the pairing, as far as notifications go. Nothing to announce.
        let first = try await App(stub, center: center, ledger: ledger, clock: clock)
        try await first.until { Self.read($0) }
        #expect(center.posted.isEmpty)

        // On the board, as the board words each: CC-3's REQ-1 approved through this Mac, CC-4 closed (its
        // warning first), CC-5 sent back, CC-3 paused, CC-2 canceled. And a machine's row that
        // quotes the board, which says nothing.
        try await Task.sleep(for: .seconds(1))
        clock.now = Date()
        try await stub.event(
            task: "CC-3", type: "access_approved",
            reason: "write on The core — approved — for 4h — live grant widened — declaration amended — via mac",
            request: ("REQ-1", "approved"))
        try await stub.event(task: "CC-4", type: "close", reason: "warning — 3 changed file(s) are in no zone: README.md")
        try await stub.event(task: "CC-4", type: "close", reason: "In Review → Done", state: "Done")
        try await stub.event(
            task: "CC-5", type: "gate_passed",
            reason: "In Review → In Progress — sent back: The timing test still fails. — grant issued for task/CC-5-the-menu",
            state: "In Progress")
        try await stub.event(
            task: "CC-3", type: "transition", reason: "In Progress → Todo — waiting on the API — work left on task/CC-3, grant revoked",
            state: "Todo")
        try await stub.event(
            task: "CC-2", type: "canceled", reason: "In Progress → Canceled — Superseded. — work left on task/CC-2, grant revoked",
            state: "Canceled")
        try await stub.event(task: "CC-1", type: "mutation", reason: "In Review → Done")
        try await first.until(within: .seconds(60)) { $0.events?.rows.count == 5 }
        #expect(first.view?.events?.rows.map(\.kind) == [.canceled, .paused, .sentBack, .closed, .approved])
        let lines = [
            "Access approved on pow/cc-app · CC-3: write on The core", "CC-4 was closed · The window",
            "CC-5 was sent back · The menu", "CC-3 was paused · The reader", "CC-2 was canceled · The core",
        ]
        #expect(Set(center.posted.map(\.line)) == Set(lines), "\(center.posted.map(\.line))")
        #expect(center.posted.count == 5)
        #expect(Set(center.posted.map(\.place)) == [
            .requests(board), .task(board, "CC-4"), .task(board, "CC-5"), .task(board, "CC-3"), .task(board, "CC-2"),
        ])
        await first.quit()

        // A launch: a new core reads the same events again from its feed's 15 minutes back;
        // nothing is announced again.
        center.clearRecord()
        clock.now = Date()
        let second = try await App(stub, center: center, ledger: ledger, clock: clock)
        try await second.until(within: .seconds(60)) { Self.read($0) && $0.events?.rows.count == 5 }
        #expect(center.posted.isEmpty)

        // A grant expired: CC-5, back In Progress, is granted until 10 minutes from now. It is
        // scheduled at that end, beside CC-7's grant about to end.
        clock.now = Date()
        let end = clock.now + 10 * 60
        try await stub.grant("CC-5", expires: Self.iso(end))
        try await second.until(within: .seconds(60)) { view in
            guard case .granted = view.inProgress?.rows.first(where: { $0.id == "CC-5" })?.grant else { return false }
            return true
        }
        let scheduled = center.pending["expired|pow/cc-app|CC-5"]
        #expect(scheduled?.notification.line == "Grant expired · CC-5 · The menu")
        #expect(scheduled?.notification.place == .task(board, "CC-5"))
        #expect(abs((scheduled?.at.timeIntervalSince(end)) ?? 99) < 1)
        // The grant renewal's gate_passed said nothing happened.
        #expect(second.view?.events?.rows.count == 5)
        // Turned off: taken back at once.
        second.notifier.set(.expired, on: false, for: board)
        await second.notifier.settled()
        #expect(center.cancelled.contains("expired|pow/cc-app|CC-5"))
        await second.quit()

        // The file holds ids and times only.
        let text = try String(contentsOf: ledger, encoding: .utf8)
        #expect(!text.contains("The core") && !text.contains("The menu") && !text.contains("timing test") && !text.contains("ccm_"))
        #expect(NotificationLedgerFile(url: ledger).load()?.boards["pow/cc-app"]?.events?.count == 5)
    }
}
