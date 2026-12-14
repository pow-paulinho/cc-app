import CCBoardView
import Foundation
import Testing
@testable import CCStudioModel

/// What a room shows as the core's views of a board come in, one after another, through
/// ``StudioState``: a read again over a failure, a core started again, and a board the core
/// holds no key for.
@Suite struct StudioReadsTests {
    let ccApp = BoardName(tenant: "pow", repo: "cc-app")!
    /// 2026-12-12 10:00:00 UTC.
    let now = Date(timeIntervalSince1970: 1_797_069_600)
    let context: StudioContext

    init() {
        context = StudioContext(
            now: now, locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!,
            links: StudioLinks(base: "https://dash.commitcycle.com")!)
    }

    /// An ISO 8601 time, `seconds` from the pinned clock.
    func iso(_ seconds: TimeInterval) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: now.addingTimeInterval(seconds))
    }

    /// pow/cc-app as the core sends it: read 5 minutes ago unless `read` is nil, with two
    /// tasks In Progress and a request, in `status`.
    func view(_ status: BoardView.Status, message: String? = nil, read: TimeInterval? = -5 * 60) -> BoardView.Snapshot {
        guard let read else { return BoardView.Snapshot(board: "pow/cc-app", status: status, message: message) }
        return BoardView.Snapshot(
            board: "pow/cc-app", status: status, message: message, lastOkAt: iso(read),
            counts: BoardView.Counts(triage: 0, todo: 1, inProgress: 2, inReview: 0, done: 3, canceled: 0),
            inProgress: BoardView.Rows(rows: [
                BoardView.InProgressTask(id: "CC-14", title: "The Studio window", grant: .noGrant),
                BoardView.InProgressTask(id: "CC-15", title: "The onboarding", grant: .noGrant),
            ]),
            inReview: BoardView.Rows(rows: []),
            requests: BoardView.Rows(rows: [
                BoardView.AccessRequest(
                    id: "REQ-4", taskId: "CC-14", zoneId: "release", mode: .write, reason: "CI", alternative: "None",
                    requestedBy: "agent@example.com")
            ]),
            zones: BoardView.Rows(rows: []))
    }

    func room(_ state: StudioState) -> Room {
        StudioPresenter.screen(state, appearance: .system, context: context).room!
    }

    /// pow/cc-app read by a core, which then stopped and was started again.
    func restarted() -> StudioState {
        var state = StudioState(paired: [ccApp])
        state.coreChanged(.running(version: "0.4.0"))
        state.receive(view(.ok))
        state.coreChanged(.stopped)
        state.coreChanged(.starting)
        state.coreChanged(.running(version: "0.4.0"))
        return state
    }

    // MARK: - A core started again (T1)

    @Test func afterARestartTheNewCoresFailureShowsItsOwnLineAndButton() {
        let lines: [(BoardView.Status, String, String)] = [
            (.notPaired, "Pair again", "This Mac's key no longer works on pow/cc-app: the board stopped accepting it. Pair it again to read it."),
            (.unreachable, "Retry", "Could not reach dash.commitcycle.com. Showing the last good read, from 5\u{00A0}min ago."),
        ]
        for (status, label, text) in lines {
            var state = restarted()
            // Until the new core says something of the board, the rows are the old core's.
            state.receive(view(.unchecked, read: nil))
            state.receive(view(.updating, read: nil))
            #expect(state.views[ccApp]?.isStale == true, "\(status)")
            #expect(room(state).notice?.tone == .info, "\(status)")
            // A new core never has a last_ok_at: its failure comes without one.
            state.receive(view(status, message: status == .unreachable ? "Could not reach dash.commitcycle.com." : nil, read: nil))
            #expect(state.views[ccApp]?.isStale == false, "\(status)")
            let shown = room(state)
            #expect(shown.notice?.button?.label == label, "\(status): \(String(describing: shown.notice))")
            #expect(shown.notice?.text == text, "\(status)")
            // The last good rows stay under a failure; under a key the board refused, none do,
            // as in the menu (CC-6).
            #expect(shown.inProgress?.rows.count == (status == .notPaired ? nil : 2), "\(status)")
            #expect(shown.lastRead == "Updated 5\u{00A0}min ago", "\(status)")
        }
    }

    @Test func aRestartedCoresFirstViewKeepsTheOldRowsAndRequests() {
        var state = restarted()
        state.receive(view(.unchecked, read: nil))
        let held = state.views[ccApp]?.view
        #expect(held?.requests?.rows.map(\.id) == ["REQ-4"])
        #expect(held?.inProgress?.rows.count == 2)
        #expect(room(state).waiting?.requests?.text == "1 access request · Decide in the console")
    }

    // MARK: - A read again over a failure (T2)

    @Test func aReadAgainKeepsTheFailuresLineAndShowsRetryBusyUntilItSettles() {
        var state = StudioState(paired: [ccApp])
        state.coreChanged(.running(version: "0.4.0"))
        state.receive(view(.ok))
        let failed = view(.unreachable, message: "Could not reach dash.commitcycle.com.")
        state.receive(failed)
        let before = room(state)
        #expect(before.notice?.button == NoticeButton(label: "Retry", action: .readAgain(ccApp)))

        // The core reads it again: updating, with no message, for the whole read.
        state.receive(view(.updating))
        let during = room(state)
        #expect(state.views[ccApp]?.view.status == .unreachable)
        #expect(state.views[ccApp]?.isReading == true)
        #expect(during.notice?.text == before.notice?.text)
        #expect(during.notice?.button == NoticeButton(label: "Retry", action: .readAgain(ccApp), isBusy: true))
        #expect(during.lastRead == "Updated 5\u{00A0}min ago")
        #expect(during.inProgress == before.inProgress)

        // The read fails again: the line stays, and Retry can be pressed.
        state.receive(failed)
        #expect(room(state).notice == before.notice)
        #expect(state.views[ccApp]?.isReading == false)

        // A read that works clears it.
        state.receive(view(.updating))
        state.receive(view(.ok, read: -1))
        #expect(room(state).notice == nil)
        #expect(room(state).lastRead == "Updated 1\u{00A0}s ago")
    }

    @Test func everyStatusWithALineKeepsItThroughAReadAgain() {
        for status in [BoardView.Status.unreachable, .paused, .wrongBoard, .tooOld, .outsidePerimeter, .rejected] {
            var state = StudioState(paired: [ccApp], core: .running(version: "0.4.0"))
            state.receive(view(status, message: "The board said so."))
            let line = room(state).notice
            #expect(line != nil, "\(status)")
            state.receive(view(.updating))
            #expect(room(state).notice?.text == line?.text, "\(status)")
            #expect(room(state).notice?.tone == line?.tone, "\(status)")
        }
        // A key the board no longer takes is never read again: updating over it is a read
        // with the new key a pairing again brought, and the line that said pair it goes.
        var repaired = StudioState(paired: [ccApp], core: .running(version: "0.4.0"))
        repaired.receive(view(.notPaired, message: "pow/cc-app no longer accepts this Mac's key."))
        #expect(room(repaired).notice?.button?.label == "Pair again")
        repaired.receive(view(.updating))
        #expect(repaired.views[ccApp]?.view.status == .updating)
        #expect(repaired.views[ccApp]?.isReading == false)
        #expect(room(repaired).notice == nil)
        #expect(room(repaired).lastRead == "Updating…")
        // Over a read that worked, updating is a read under way, as before.
        var state = StudioState(paired: [ccApp], core: .running(version: "0.4.0"))
        state.receive(view(.ok))
        state.receive(view(.updating))
        #expect(state.views[ccApp]?.view.status == .updating)
        #expect(state.views[ccApp]?.isReading == false)
        #expect(room(state).lastRead == "Updating…")
    }

    // MARK: - Asked to read again (T13)

    @Test func retryIsBusyFromThePressUntilTheCoreAnswersWithARead() {
        var state = StudioState(paired: [ccApp], core: .running(version: "0.4.0"))
        state.receive(view(.unreachable, message: "Could not reach dash.commitcycle.com."))
        state.ask(ccApp)
        #expect(room(state).notice?.button?.isBusy == true)
        // The core began the read: its view comes, and the read keeps Retry busy.
        state.receive(view(.updating))
        #expect(state.asked.isEmpty)
        #expect(room(state).notice?.button?.isBusy == true)
        state.receive(view(.unreachable, message: "Could not reach dash.commitcycle.com."))
        #expect(room(state).notice?.button?.isBusy == false)
        // An ask the core answers without a read leaves Retry as it was.
        state.ask(ccApp)
        state.answered(ccApp)
        #expect(room(state).notice?.button?.isBusy == false)
    }

    // MARK: - A board the core holds no key for (T3)

    @Test func aListedBoardTheCoreDoesNotHoldIsNotReadAndOffersPairAgain() {
        var state = StudioState(paired: [ccApp], core: .running(version: "0.4.0"))
        // Until the reader says what the core holds, a board with no view is being read.
        #expect(room(state).loading == RoomLoading(text: "Reading pow/cc-app for the first time…", isBusy: true))
        state.coreHolds([])
        #expect(state.isUnheld(ccApp))
        let shown = room(state)
        #expect(shown.lastRead == "Not read yet")
        #expect(shown.loading == RoomLoading(text: "Nothing has been read from pow/cc-app yet.", isBusy: false))
        #expect(shown.notice?.tone == .warning)
        #expect(
            shown.notice?.text
                == "CC's core has no key it can use for pow/cc-app, so nothing reads it. Pair it again to read it.")
        #expect(shown.notice?.button == NoticeButton(label: "Pair again", action: .showPairing))
        let row = StudioPresenter.screen(state, appearance: .system, context: context).boards.first
        #expect(row?.voiceOver == "pow/cc-app, not read yet")

        // Once the core holds it, it is read.
        state.coreHolds(["pow/cc-app"])
        #expect(!state.isUnheld(ccApp))
        #expect(room(state).loading?.isBusy == true)
        #expect(room(state).notice == nil)
    }

    @Test func aBoardListedIsTheCoresOrNotOnceTheHandOverIsOver() {
        // At launch: the boards are handed over as the core starts, and its boards.set
        // answered that it holds none, as when the Keychain would not give the key.
        var state = StudioState(core: .running(version: "0.4.0"))
        state.pair([ccApp])
        #expect(!state.isUnheld(ccApp))
        state.handedOver([])
        #expect(state.isUnheld(ccApp))
        // Paired after it: being handed over, then the core's, as its answer said.
        let commitcycle = BoardName(tenant: "pow", repo: "commitcycle")!
        state.pair([ccApp, commitcycle])
        state.coreHolds([])
        #expect(!state.isUnheld(commitcycle))
        state.handedOver(["pow/commitcycle"])
        #expect(!state.isUnheld(commitcycle))
        #expect(state.isUnheld(ccApp))
        // A boards.set that answered nothing: what the reader last said decides.
        let other = BoardName(tenant: "pow", repo: "other")!
        state.pair([ccApp, commitcycle, other])
        state.handedOver(nil)
        #expect(state.isUnheld(other))
        #expect(!state.isUnheld(commitcycle))
        // A board the reader names is the core's at once, and unheld once it says otherwise.
        let fourth = BoardName(tenant: "pow", repo: "fourth")!
        state.pair([ccApp, commitcycle, other, fourth])
        state.coreHolds(["pow/commitcycle", "pow/fourth"])
        #expect(!state.isUnheld(fourth))
        state.coreHolds(["pow/commitcycle"])
        #expect(state.isUnheld(fourth))
    }

    @Test func aBoardBeingPairedIsNotCalledUnheldHoweverManyRoundsGoBy() {
        var state = StudioState(paired: [], core: .running(version: "0.4.0"))
        state.coreHolds([])
        // Paired just now: its key is in the Keychain, and the boards.set that hands it to
        // the core can wait on a Keychain prompt while the reader's rounds go by.
        state.pair([ccApp])
        for _ in 1...10 { state.coreHolds([]) }
        #expect(!state.isUnheld(ccApp))
        #expect(room(state).loading?.isBusy == true)
    }

    @Test func aBoardWithAViewOrACoreNotRunningIsNeverCalledUnheld() {
        var state = StudioState(paired: [ccApp], core: .running(version: "0.4.0"))
        state.receive(view(.ok))
        state.coreHolds([])
        // A view the reader still gives: it is the core's, whatever the list said first.
        #expect(!state.isUnheld(ccApp))
        state.remove("pow/cc-app")
        #expect(state.isUnheld(ccApp))
        state.coreChanged(.stopped)
        #expect(!state.isUnheld(ccApp))
    }
    // MARK: - A key the board refused (CC-6)

    /// What the sidebar row, the room and the menu each say of pow/cc-app, with times in 24 hours.
    func said(_ state: StudioState) -> (row: BoardRow, room: Room, menu: MenuSection) {
        let context = StudioContext(
            now: now, locale: Locale(identifier: "en_GB"), timeZone: TimeZone(identifier: "UTC")!,
            links: StudioLinks(base: "https://dash.commitcycle.com")!)
        let screen = StudioPresenter.screen(state, appearance: .system, context: context)
        return (screen.boards[0], screen.room!, MenuPresenter.screen(state, keyed: [ccApp], context: context).sections[0])
    }

    /// The three say the key stopped working, and show nothing read before it.
    func saysNotPaired(_ state: StudioState, _ moment: String) {
        let (row, room, menu) = said(state)
        #expect(row.text == "pow/cc-app", "\(moment)")
        #expect(row.waiting == nil, "\(moment)")
        #expect(row.notPaired == "Not paired any more", "\(moment)")
        #expect(row.voiceOver == "pow/cc-app, not paired any more", "\(moment)")
        #expect(
            room.notice
                == Notice(
                    tone: .danger,
                    text: "This Mac's key no longer works on pow/cc-app: the board stopped accepting it. Pair it again to read it.",
                    button: NoticeButton(label: "Pair again", action: .showPairing)), "\(moment)")
        #expect(room.counts == nil && room.inProgress == nil && room.waiting == nil && room.zones == nil, "\(moment)")
        #expect(room.loading == nil, "\(moment)")
        #expect(room.lastRead == "Updated 5\u{00A0}min ago", "\(moment)")
        #expect(menu.status == "Not paired any more · pair it again to read it", "\(moment)")
        #expect(menu.parts == nil && menu.rows.isEmpty, "\(moment)")
    }

    @Test func aBoardWhoseKeyStoppedWorkingSaysSoInTheSidebarAndTheRoomAsTheMenuDoesAcrossARestart() {
        var state = StudioState(paired: [ccApp], core: .running(version: "0.4.0"))
        state.receive(view(.ok))
        #expect(said(state).row.waiting == "1 waiting")
        state.receive(view(.notPaired, message: "pow/cc-app no longer accepts this Mac's key."))
        saysNotPaired(state, "refused")
        // The core starts again: no 'Not updating while the core starts again', no old counts.
        state.coreChanged(.starting)
        saysNotPaired(state, "starting")
        // The new core, handed the key the board refused, says nothing of it at first, then
        // reads it: no 'From before the core started again'.
        state.coreChanged(.running(version: "0.4.0"))
        state.receive(view(.unchecked, read: nil))
        saysNotPaired(state, "new core, unchecked")
        state.receive(view(.updating, read: nil))
        saysNotPaired(state, "new core, reading")
        // It cannot reach the board: whether the key works is still unknown.
        state.receive(view(.unreachable, message: "Could not reach dash.commitcycle.com.", read: nil))
        saysNotPaired(state, "new core, unreachable")
        state.receive(view(.notPaired, read: nil))
        saysNotPaired(state, "new core, refused")
        // The core stops for good: still the board's own line.
        state.coreChanged(.stopped)
        saysNotPaired(state, "core stopped")
        // A core reads it with a key that works: the rows are back.
        state.coreChanged(.running(version: "0.4.0"))
        state.receive(view(.ok, read: -1))
        let (row, room, menu) = said(state)
        #expect(row.notPaired == nil && row.waiting == "1 waiting")
        #expect(room.notice == nil)
        #expect(room.inProgress?.rows.count == 2)
        #expect(menu.status == nil && menu.parts == "1 request · 2 working")
    }

    @Test func pairingAgainEndsNotPairedOnceTheCoreSaysAnythingElseOfTheBoard() {
        // While the core that said it runs: paired again, the core holds a new key, and what
        // it says next is said with it, a read under way, then a board it cannot reach.
        var state = StudioState(paired: [ccApp], core: .running(version: "0.4.0"))
        state.receive(view(.ok))
        state.receive(view(.notPaired, message: "pow/cc-app no longer accepts this Mac's key."))
        state.keyStored(ccApp)
        saysNotPaired(state, "stored, not handed yet")
        state.receive(view(.updating))
        var shown = said(state)
        #expect(shown.row.notPaired == nil && shown.row.waiting == "1 waiting")
        #expect(shown.room.notice == nil && shown.room.inProgress?.rows.count == 2)
        #expect(shown.room.lastRead == "Updating…")
        #expect(shown.menu.status == nil && shown.menu.parts == "1 request · 2 working")
        state.receive(view(.unreachable, message: "Could not reach dash.commitcycle.com."))
        shown = said(state)
        #expect(shown.menu.status == "Cannot be reached · last good read at 09:55")
        #expect(shown.room.notice?.button?.label == "Retry")
        #expect(shown.row.notPaired == nil)

        // Across a restart: the new core's views say nothing of the key until it is paired
        // again; then the first, before any read, already is the new key's.
        var restarted = StudioState(paired: [ccApp], core: .running(version: "0.4.0"))
        restarted.receive(view(.ok))
        restarted.receive(view(.notPaired, message: "pow/cc-app no longer accepts this Mac's key."))
        restarted.coreChanged(.starting)
        restarted.coreChanged(.running(version: "0.4.0"))
        restarted.receive(view(.unchecked, read: nil))
        saysNotPaired(restarted, "new core, before the pairing")
        restarted.keyStored(ccApp)
        restarted.receive(view(.unchecked, read: nil))
        shown = said(restarted)
        #expect(shown.row.notPaired == nil)
        #expect(shown.room.notice?.tone == .info)
        #expect(shown.menu.status == "From before the core started again · last good read at 09:55")
        var paused = view(.paused, message: "pow/cc-app is rate limited; reading it again in 60 s.", read: nil)
        paused.until = iso(60)
        restarted.receive(paused)
        shown = said(restarted)
        #expect(shown.menu.status == "Asked this Mac to slow down · reads again at 10:01 · last good read at 09:55")
        #expect(shown.room.notice?.text == "pow/cc-app asked this Mac to slow down. CC reads it again at 10:01.")
        #expect(shown.row.notPaired == nil && shown.row.waiting == "1 waiting")
    }
}
