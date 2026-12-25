import CCBoardView
import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// The Studio's link to the core, as the app makes it: the window's events reach the board
/// reader, the reader's views and the boards the core holds reach the model, and ⌘R and
/// Retry use the core's answer.
@Suite @MainActor struct StudioLinkTests {
    let ccApp = BoardName(tenant: "pow", repo: "cc-app")!
    let other = BoardName(tenant: "pow", repo: "other")!

    /// A link on a reader that polls `core` every 20 ms, asking again after a too_soon every
    /// 30 ms, and a model it feeds, holding `state`: a core that runs, unless given.
    func linked(
        _ core: ReaderCore, state: StudioState = StudioState(core: .running(version: "0.1.0")),
        handOvers: AsyncStream<[String]?>? = nil
    ) -> (StudioLink, StudioModel) {
        let link = StudioLink(
            reader: BoardViewPoller(core: core, interval: .milliseconds(20)), handOvers: handOvers, askAgainAfter: .milliseconds(30))
        let model = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
            actions: link.actions(open: { _ in }, showPairing: {}, setAppearance: { _ in }), state: state)
        link.feed(model)
        return (link, model)
    }

    @Test func theWindowsEventsReachTheReaderAndClosingStopsItsReads() async throws {
        let core = ReaderCore()
        let (link, _) = linked(core)
        await link.events.opened()
        try await until { core.calls.contains(BoardsStatus.name) }
        await link.events.cameForward()
        await link.events.closed()
        let visibles = core.visibles
        #expect(visibles.first == "true")
        #expect(visibles.contains("true forward"))
        // The core reads nothing more once the window has closed.
        #expect(visibles.last == "false", "\(visibles)")
        let calls = core.calls.count
        // A fixed wait, for nothing to happen in it.
        try await Task.sleep(for: .milliseconds(100))
        #expect(core.calls.count == calls)
    }

    @Test func theReadersViewsAndTheBoardsTheCoreHoldsReachTheModel() async throws {
        // pow/other is listed, with a key in use the core did not take as it started.
        let core = ReaderCore(boards: ["pow/cc-app"])
        let (handOvers, handOver) = AsyncStream.makeStream(of: [String]?.self)
        let (link, model) = linked(core, handOvers: handOvers)
        model.paired([ccApp, other])
        await link.events.opened()
        try await until { model.state.views[ccApp] != nil }
        // Until the hand-over is over, pow/other is being handed to the core, however many
        // rounds say the core does not hold it.
        let asked = core.viewsAsked
        try await until { core.viewsAsked >= asked + 5 }
        #expect(!model.state.isUnheld(other))
        handOver.yield(["pow/cc-app"])
        try await until { model.state.isUnheld(other) }
        model.select(other)
        let room = try #require(model.screen.room)
        #expect(room.lastRead == "Not read yet")
        #expect(room.loading?.isBusy == false)
        #expect(room.notice?.text == "CC's core has no key it can use for pow/other, so nothing reads it. Pair it again to read it.")
        #expect(room.notice?.button?.action == .showPairing)
        model.select(ccApp)
        #expect(model.screen.room?.notice?.text.hasPrefix("Could not reach dash.commitcycle.com.") == true)
        await link.events.closed()
    }

    @Test func aPageOpenedInTheModelIsReadThroughTheReaderAndClosedWhenThePersonGoesBack() async throws {
        let core = ReaderCore(boards: ["pow/cc-app"])
        var state = StudioState(paired: [ccApp], core: .running(version: "0.1.0"))
        state.select(ccApp)
        let (link, model) = linked(core, state: state)
        await link.events.opened()
        model.open(.zones(ccApp))
        try await until { model.state.read(.zones(ccApp))?.state == .content }
        #expect(model.screen.page?.empty?.title == "No zones agreed yet")
        #expect(core.calls.contains("\(PageOpen.name) zones"))
        // Back: the page closes in the core too.
        model.back()
        await link.pagesHanded()
        #expect(core.calls.last { $0.hasPrefix(PageClose.name) } == "\(PageClose.name) page-1")
        #expect(model.screen.page == nil)
        // Show 30 more under In Progress: the reader asks the core for 60 of that list, and
        // leaves In Review at its 30.
        #expect(core.viewRows.isEmpty)
        model.showMore(.inProgress, of: ccApp)
        await link.pagesHanded()
        try await until { core.viewRows.last == "pow/cc-app 60/-" }
        // Then under In Review: each list at its own count.
        model.showMore(.inReview, of: ccApp)
        await link.pagesHanded()
        try await until { core.viewRows.last == "pow/cc-app 60/60" }
        #expect(!core.viewRows.contains { $0.hasSuffix("60/-") && $0 != "pow/cc-app 60/-" })
        await link.events.closed()
    }

    @Test func retryAsksAgainOnceTheFloorHasPassedAndShowsItIsWorking() async throws {
        // Within 20 seconds of the last read's start, the core reads nothing: too_soon.
        let core = ReaderCore(refreshes: [.tooSoon, .tooSoon, .reading], readStartsOnRefresh: true)
        let (link, model) = linked(core)
        model.paired([ccApp])
        await link.events.opened()
        try await until { model.screen.room?.notice?.button?.label == "Retry" }
        #expect(model.screen.room?.notice?.button?.isBusy == false)

        model.actions.readAgain(ccApp)
        #expect(model.screen.room?.notice?.button?.isBusy == true)
        // A second press while the core is asked asks nothing more.
        model.actions.readAgain(ccApp)
        try await until { core.refreshed.count == 3 }
        // The core reads it: Retry stays busy while the read runs, and once it ends is Retry again.
        try await until { model.state.views[ccApp]?.isReading == true }
        #expect(model.screen.room?.notice?.button?.isBusy == true)
        core.read(status: "unreachable")
        try await until { model.screen.room?.notice?.button?.isBusy == false }
        await link.asksAnswered()
        #expect(core.refreshed == ["pow/cc-app", "pow/cc-app", "pow/cc-app"])
        await link.events.closed()
    }

    @Test func retryStopsWorkingOnceTheReadEndsThoughItEndsAsTheLastOneDid() async throws {
        // The core starts the read as it answers, and the read fails at once, as a board on
        // a port that refuses does, meeting what the last one met: the view, and so its
        // revision, is the one the poll holds, and no round sees the read under way.
        let core = ReaderCore(refreshes: [.reading])
        let (link, model) = linked(core)
        model.paired([ccApp])
        await link.events.opened()
        try await until { model.screen.room?.notice?.button?.label == "Retry" }
        model.actions.readAgain(ccApp)
        #expect(model.screen.room?.notice?.button?.isBusy == true)
        try await until { model.screen.room?.notice?.button?.isBusy == false }
        #expect(model.state.asked.isEmpty)
        #expect(model.screen.room?.notice?.text.hasPrefix("Could not reach dash.commitcycle.com.") == true)
        await link.events.closed()
    }

    @Test func retryKeepsWorkingWhileTheReadIsUnderWay() async throws {
        // The core starts the read as it answers, and it runs: rounds of the poll go by.
        let core = ReaderCore(refreshes: [.reading], readStartsOnRefresh: true)
        let (link, model) = linked(core)
        model.paired([ccApp])
        await link.events.opened()
        try await until { model.screen.room?.notice?.button?.label == "Retry" }
        model.actions.readAgain(ccApp)
        try await until { core.refreshed.count == 1 }
        let asked = core.viewsAsked
        try await until { core.viewsAsked >= asked + 5 }
        #expect(model.screen.room?.notice?.button?.isBusy == true)
        #expect(model.screen.room?.notice?.text.hasPrefix("Could not reach dash.commitcycle.com.") == true)
        // The read ends, meeting what the last one met.
        core.read(status: "unreachable")
        try await until { model.screen.room?.notice?.button?.isBusy == false }
        #expect(model.state.asked.isEmpty)
        await link.events.closed()
    }

    @Test func anAskTheCoreDoesNotTakeLeavesRetryAsItWas() async throws {
        for answer in [ReaderCore.Refresh.hidden, .paused, .notPaired, .unknownBoard] {
            let core = ReaderCore(refreshes: [answer])
            let (link, model) = linked(core)
            model.paired([ccApp])
            await link.events.opened()
            try await until { model.screen.room?.notice?.button?.label == "Retry" }
            model.actions.readAgain(ccApp)
            await link.asksAnswered()
            #expect(core.refreshed == ["pow/cc-app"], "\(answer)")
            #expect(model.state.asked.isEmpty, "\(answer)")
            #expect(model.screen.room?.notice?.button?.isBusy == false, "\(answer)")
            await link.events.closed()
        }
    }

    @Test func theCoreIsAskedAtMostSoManyTimes() async throws {
        let core = ReaderCore(refreshes: [.tooSoon])
        let link = StudioLink(
            reader: BoardViewPoller(core: core, interval: .milliseconds(20)), askAgainAfter: .milliseconds(5), tries: 4)
        link.readAgain(ccApp)
        await link.asksAnswered()
        #expect(core.refreshed.count == 4)
    }

    /// Waits up to 5 seconds for `condition`.
    func until(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            try #require(ContinuousClock.now < deadline, "never got there")
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

/// A core with a board reader, from a script: pow/cc-app, which could not be reached in
/// its last read, its answers to board.refresh in order, the last one again and again, and
/// a note of every call. As the core's, a view's revision is its content's: a read that
/// ends as the last one did leaves it where it was.
final class ReaderCore: CoreCalling, @unchecked Sendable {
    enum Refresh: Sendable, CustomStringConvertible {
        case reading, tooSoon, paused, notPaired, hidden, unknownBoard

        var description: String {
            switch self {
            case .reading: "reading"
            case .tooSoon: "too_soon"
            case .paused: "paused"
            case .notPaired: "not_paired"
            case .hidden: "hidden"
            case .unknownBoard: "unknown_board"
            }
        }
    }

    private let lock = NSLock()
    private let boards: [String]
    private var refreshes: [Refresh]
    private let readStartsOnRefresh: Bool
    private var status = "unreachable"
    /// Each content's revision, in the order they were first shown.
    private var revisions: [String: Int] = [:]
    private var taken: [String] = []
    private var asked: [String] = []
    private var rowsAsked: [String] = []
    /// The place of each page opened, page-1 first.
    private var pages: [PageView.Place] = []

    /// With `readStartsOnRefresh`, a board.refresh answered `reading` starts a read that
    /// runs until ``read(status:)`` ends it; without, the read is over as the core answers.
    init(boards: [String] = ["pow/cc-app"], refreshes: [Refresh] = [.reading], readStartsOnRefresh: Bool = false) {
        self.boards = boards
        self.refreshes = refreshes
        self.readStartsOnRefresh = readStartsOnRefresh
    }

    /// The core's view of pow/cc-app from now on: in `status`, at its content's revision.
    func read(status: String) {
        lock.lock()
        defer { lock.unlock() }
        self.status = status
    }

    /// How many board.view calls the core has answered.
    var viewsAsked: Int {
        calls.filter { $0 == BoardView.name }.count
    }

    private func revision(of status: String) -> Int {
        if let revision = revisions[status] { return revision }
        revisions[status] = revisions.count + 1
        return revisions.count
    }

    /// Every call, in order: its method, and for reader.visible what it said.
    var calls: [String] {
        lock.lock()
        defer { lock.unlock() }
        return taken
    }

    /// What each reader.visible said: true, true forward, or false.
    var visibles: [String] {
        calls.compactMap { $0.hasPrefix(ReaderVisible.name + " ") ? String($0.dropFirst(ReaderVisible.name.count + 1)) : nil }
    }

    /// The rows each board.view asked for, as '<board> <In Progress>/<In Review>', '-' for the
    /// core's first 30: only the calls that asked for more of a list.
    var viewRows: [String] {
        lock.lock()
        defer { lock.unlock() }
        return rowsAsked
    }

    /// The board each board.refresh named, in order.
    var refreshed: [String] {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }

    func call<Method: CoreMethod>(_ method: Method.Type, _ params: Method.Params?, timeout: Duration) async throws -> Method.Result {
        let encoded = try JSONEncoder().encode(params)
        let json = try answer(Method.name, encoded)
        return try JSONDecoder().decode(Method.Result.self, from: Data(json.utf8))
    }

    private func answer(_ method: String, _ params: Data) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        switch method {
        case ReaderVisible.name:
            let said = try JSONDecoder().decode(ReaderVisible.Params.self, from: params)
            taken.append("\(method) \(said.visible)" + (said.forward == true ? " forward" : ""))
            return #"{"visible":\#(said.visible)}"#
        case BoardsStatus.name:
            taken.append(method)
            let rows = boards.map { #"{"board":"\#($0)","base":"https://dash.commitcycle.com","status":"unreachable"}"# }
            return #"{"boards":[\#(rows.joined(separator: ","))]}"#
        case PageOpen.name:
            let said = try JSONDecoder().decode(PageOpen.Params.self, from: params)
            pages.append(said.place)
            taken.append("\(method) \(said.place)")
            return #"{"page":"page-\#(pages.count)"}"#
        case PageView.name:
            let page = try JSONDecoder().decode(PageView.Params.self, from: params).page
            taken.append(method)
            guard let index = Int(page.dropFirst("page-".count)), pages.indices.contains(index - 1) else {
                throw CoreProcess.Failure.refused(CoreError(code: .unknownPage, message: "This core holds no page \(page)."))
            }
            var view = PageView.Snapshot(
                page: page, board: boards[0], place: pages[index - 1], state: .content, lastOkAt: "2026-12-12T09:55:00.000Z")
            view.zones = PageView.Rows(rows: [])
            let encoded = String(decoding: try JSONEncoder().encode(view), as: UTF8.self)
            return #"{"page":"\#(page)","revision":"000000000000000\#(index)","view":\#(encoded)}"#
        case PageClose.name:
            let page = try JSONDecoder().decode(PageClose.Params.self, from: params).page
            taken.append("\(method) \(page)")
            return #"{"page":"\#(page)","closed":true}"#
        // CC-33: more of a page, noted with what it asked for.
        case PageMore.name:
            let said = try JSONDecoder().decode(PageMore.Params.self, from: params)
            taken.append("\(method) \(said.page) \(said.part?.rawValue ?? "history")")
            return #"{"page":"\#(said.page)","outcome":"reading"}"#
        case BoardRefresh.name:
            taken.append(method)
            let board = try JSONDecoder().decode(BoardRefresh.Params.self, from: params).board
            asked.append(board)
            let next = refreshes.count > 1 ? refreshes.removeFirst() : refreshes[0]
            if case .unknownBoard = next {
                throw CoreError(code: .unknownBoard, message: "The core holds no key for \(board).")
            }
            if case .reading = next, readStartsOnRefresh { status = "updating" }
            return #"{"board":"\#(board)","outcome":"\#(next)"}"#
        default:
            taken.append(method)
            let said = try JSONDecoder().decode(BoardView.Params.self, from: params)
            let board = said.board
            if said.inProgressRows != nil || said.inReviewRows != nil {
                rowsAsked.append("\(board) \(said.inProgressRows.map(String.init) ?? "-")/\(said.inReviewRows.map(String.init) ?? "-")")
            }
            let message = status == "unreachable" ? #","message":"Could not reach dash.commitcycle.com.""# : ""
            return #"""
                {"board":"\#(board)","revision":"\#(String(format: "%016d", revision(of: status)))","view":{"board":"\#(board)","status":"\#(status)"\#(message),"last_ok_at":"2026-12-12T09:55:00.000Z"}}
                """#
        }
    }
}
