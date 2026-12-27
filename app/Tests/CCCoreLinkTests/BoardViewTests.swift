import Foundation
import Testing
@testable import CCCoreLink

/// The stub board, compiled from core/test/stub-board-main.ts, when the run names it in
/// CC_STUB_BOARD_BIN. It serves pow/cc-app on this machine's loopback, says where on its
/// first line, and takes commands on stdin.
struct StubBoard {
    static var executable: URL? {
        guard let path = ProcessInfo.processInfo.environment["CC_STUB_BOARD_BIN"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    struct Hello: Decodable {
        let base: String
        let board: String
        let key: String
    }

    struct Requests: Decodable {
        struct Request: Decodable {
            let method: String
            let path: String
        }

        let requests: [Request]
    }

    let process: Process
    let input: Pipe
    let lines: ChildLines
    let hello: Hello

    var board: String { hello.board }
    var credential: BoardCredential {
        BoardCredential(tenant: "pow", repo: "cc-app", base: hello.base, key: hello.key)
    }

    static func start() async throws -> StubBoard {
        let url = try #require(executable)
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        let lines = ChildLines(output)
        process.executableURL = url
        process.environment = CoreEnvironment.filtered(ProcessInfo.processInfo.environment)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let first = try await lines.next()
        let hello = try JSONDecoder().decode(Hello.self, from: first)
        return StubBoard(process: process, input: input, lines: lines, hello: hello)
    }

    /// Sends one command, and answers the stub's line for it.
    func send(_ command: String) async throws -> Data {
        try input.fileHandleForWriting.write(contentsOf: Data((command + "\n").utf8))
        return try await lines.next()
    }

    /// Every request the stub has answered.
    func requests() async throws -> [Requests.Request] {
        let answer = try await send(#"{"requests":true}"#)
        return try JSONDecoder().decode(Requests.self, from: answer).requests
    }

    /// Changes a task's title on the board, and moves its updated_at to now.
    func patchTitle(task: String, title: String) async throws {
        let answer = try await send(#"{"patch_title":{"task":"\#(task)","title":"\#(title)"}}"#)
        #expect(String(decoding: answer, as: UTF8.self) == #"{"ok":true}"#)
    }

    /// Moves a task on the board, which writes its transition event.
    func move(task: String, to state: String) async throws {
        let answer = try await send(#"{"move":{"task":"\#(task)","state":"\#(state)"}}"#)
        #expect(String(decoding: answer, as: UTF8.self) == #"{"ok":true}"#)
    }

    /// `down`: every answer is a 503 until it is false again. `revoke`: the key stops working.
    func set(_ command: String, _ on: Bool) async throws {
        let answer = try await send(#"{"\#(command)":\#(on)}"#)
        #expect(String(decoding: answer, as: UTF8.self) == #"{"ok":true}"#)
    }

    /// Closes its input, which ends it.
    func stop() {
        try? input.fileHandleForWriting.close()
    }
}

/// The lines a child process writes to its stdout, as they come.
final class ChildLines: @unchecked Sendable {
    private let lock = NSLock()
    private var framer = LineFramer()
    private var lines: [Data] = []

    init(_ pipe: Pipe) {
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let bytes = handle.availableData
            if bytes.isEmpty {
                handle.readabilityHandler = nil
            } else {
                self?.received(bytes)
            }
        }
    }

    private func received(_ bytes: Data) {
        lock.lock()
        defer { lock.unlock() }
        lines.append(contentsOf: (try? framer.append(bytes)) ?? [])
    }

    private func take() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return lines.isEmpty ? nil : lines.removeFirst()
    }

    /// The next line, waiting up to `limit` for it.
    func next(within limit: Duration = waitLimit) async throws -> Data {
        let deadline = ContinuousClock.now + limit
        while true {
            if let line = take() { return line }
            try #require(ContinuousClock.now < deadline, "the stub board wrote no line")
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Passes every call on to the core, and notes which method each was and when it went.
final class RecordingCore: CoreCalling, @unchecked Sendable {
    private let core: any CoreCalling
    private let lock = NSLock()
    private var sent: [(method: String, at: ContinuousClock.Instant)] = []

    init(_ core: any CoreCalling) {
        self.core = core
    }

    func call<Method: CoreMethod>(
        _ method: Method.Type, _ params: Method.Params?, timeout: Duration
    ) async throws -> Method.Result {
        note(Method.name)
        return try await core.call(method, params, timeout: timeout)
    }

    private func note(_ method: String) {
        lock.lock()
        defer { lock.unlock() }
        sent.append((method, ContinuousClock.now))
    }

    var methods: [String] {
        lock.lock()
        defer { lock.unlock() }
        return sent.map(\.method)
    }

    func times(of method: String) -> [ContinuousClock.Instant] {
        lock.lock()
        defer { lock.unlock() }
        return sent.filter { $0.method == method }.map(\.at)
    }
}

/// A core that answers from a script: boards, whose revision and view the test sets, and a
/// note of every call it took, in order.
final class ScriptedCore: CoreCalling, @unchecked Sendable {
    private let lock = NSLock()
    private var boards: [String]
    private var revision = "0000000000000001"
    private var status = "unchecked"
    private var asked: [String?] = []
    private var taken: [String] = []
    private var forwardsArrived = 0
    private let forwardTakes: Duration

    /// `forwardTakes`: how long the core takes to take a `reader.visible` that says the
    /// window came forward, as one starting again would.
    init(boards: [String] = ["pow/cc-app"], forwardTakes: Duration = .zero) {
        self.boards = boards
        self.forwardTakes = forwardTakes
    }

    /// The boards' view from now on.
    func set(revision: String, status: String) {
        lock.lock()
        defer { lock.unlock() }
        self.revision = revision
        self.status = status
    }

    /// The core holds the board no more.
    func removeBoard(_ board: String = "pow/cc-app") {
        lock.lock()
        defer { lock.unlock() }
        boards.removeAll { $0 == board }
    }

    /// The revision each board.view named, in order.
    var revisionsAsked: [String?] {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }

    /// Every call taken, in order: `reader.visible true`, `reader.visible true forward`,
    /// `reader.visible false`, `reader.follow true` or `false`, `boards.status`, or
    /// `board.view` and the board.
    var calls: [String] {
        lock.lock()
        defer { lock.unlock() }
        return taken
    }

    /// The `visible` of each `reader.visible` taken, in order.
    var visibles: [Bool] {
        calls.compactMap { call in
            guard call.hasPrefix(ReaderVisible.name) else { return nil }
            return call.contains("true")
        }
    }

    /// Waits until a `reader.visible` that says the window came forward has reached the
    /// core, taken or not.
    func waitForAForward(within limit: Duration) async throws {
        let deadline = ContinuousClock.now + limit
        while arrivedForwards == 0 {
            try #require(ContinuousClock.now < deadline, "no forward reached the core: \(calls)")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private var arrivedForwards: Int {
        lock.lock()
        defer { lock.unlock() }
        return forwardsArrived
    }

    func call<Method: CoreMethod>(
        _ method: Method.Type, _ params: Method.Params?, timeout: Duration
    ) async throws -> Method.Result {
        let encoded = try JSONEncoder().encode(params)
        if Method.name == ReaderVisible.name, try JSONDecoder().decode(ReaderVisible.Params.self, from: encoded).forward == true {
            arriveForward()
            try await Task.sleep(for: forwardTakes)
        }
        let json = answer(Method.name, encoded)
        return try JSONDecoder().decode(Method.Result.self, from: Data(json.utf8))
    }

    private func arriveForward() {
        lock.lock()
        defer { lock.unlock() }
        forwardsArrived += 1
    }

    private func answer(_ method: String, _ params: Data) -> String {
        lock.lock()
        defer { lock.unlock() }
        switch method {
        case ReaderVisible.name:
            let said = (try? JSONDecoder().decode(ReaderVisible.Params.self, from: params)) ?? ReaderVisible.Params(visible: false)
            taken.append("\(method) \(said.visible)" + (said.forward == true ? " forward" : ""))
            return #"{"visible":\#(said.visible)}"#
        case ReaderFollow.name:
            let said = (try? JSONDecoder().decode(ReaderFollow.Params.self, from: params)) ?? ReaderFollow.Params(follow: false)
            taken.append("\(method) \(said.follow)")
            return #"{"follow":\#(said.follow)}"#
        case BoardsStatus.name:
            taken.append(method)
            // A board's state has no updating, which only its view says while a read runs.
            let state = status == "updating" ? "ok" : status
            let rows = boards.map { #"{"board":"\#($0)","base":"https://dash.commitcycle.com","status":"\#(state)"}"# }
            return #"{"boards":[\#(rows.joined(separator: ","))]}"#
        default:
            let said = try? JSONDecoder().decode(BoardView.Params.self, from: params)
            let board = said?.board ?? ""
            taken.append("\(method) \(board)")
            asked.append(said?.revision)
            if said?.revision == revision {
                return #"{"board":"\#(board)","revision":"\#(revision)","unchanged":true}"#
            }
            return #"{"board":"\#(board)","revision":"\#(revision)","view":{"board":"\#(board)","status":"\#(status)"}}"#
        }
    }
}

/// Every change a poller published, in order.
final class ChangeLog: @unchecked Sendable {
    private let lock = NSLock()
    private var changes: [BoardViewPoller.Change] = []

    init(_ poller: BoardViewPoller) {
        Task {
            for await change in poller.changes {
                append(change)
            }
        }
    }

    private func append(_ change: BoardViewPoller.Change) {
        lock.lock()
        defer { lock.unlock() }
        changes.append(change)
    }

    var all: [BoardViewPoller.Change] {
        lock.lock()
        defer { lock.unlock() }
        return changes
    }

    /// The views published, with their revisions, in order.
    var views: [(view: BoardView.Snapshot, revision: String)] {
        all.compactMap { change in
            if case .view(let view, let revision) = change { return (view, revision) }
            return nil
        }
    }

    /// Waits until the views published so far satisfy `done`.
    func waitUntil(
        within limit: Duration, _ done: ([(view: BoardView.Snapshot, revision: String)]) -> Bool
    ) async throws {
        try await waitForChanges(within: limit) { _ in done(views) }
    }

    /// Waits until the changes published so far satisfy `done`.
    func waitForChanges(within limit: Duration, _ done: ([BoardViewPoller.Change]) -> Bool) async throws {
        let deadline = ContinuousClock.now + limit
        while !done(all) {
            try #require(ContinuousClock.now < deadline, "never got there: \(all)")
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

/// Whether something has happened yet.
final class Ended: @unchecked Sendable {
    private let lock = NSLock()
    private var marked = false

    func mark() {
        lock.withLock { marked = true }
    }

    var isMarked: Bool {
        lock.withLock { marked }
    }
}

/// Every list of the boards the core holds that a poller published, in order.
final class HoldingsLog: @unchecked Sendable {
    private let lock = NSLock()
    private var lists: [[String]] = []

    init(_ poller: BoardViewPoller) {
        Task {
            for await boards in poller.holdings {
                append(boards)
            }
        }
    }

    private func append(_ boards: [String]) {
        lock.lock()
        defer { lock.unlock() }
        lists.append(boards)
    }

    var all: [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return lists
    }

    /// Waits until the lists published so far satisfy `done`.
    func waitUntil(within limit: Duration, _ done: ([[String]]) -> Bool) async throws {
        let deadline = ContinuousClock.now + limit
        while !done(all) {
            try #require(ContinuousClock.now < deadline, "never got there: \(all)")
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

extension BoardView.Snapshot {
    /// Read, with the grant of every task In Progress read too.
    var isRead: Bool {
        status == .ok && inProgress?.rows.allSatisfy { $0.grant != .unread } == true
    }
}

@Suite struct BoardViewTests {
    @Test func anUnchangedAnswerCarriesNoView() throws {
        let line = Data(#"{"id":3,"result":{"board":"pow/cc-app","revision":"0123456789abcdef","unchanged":true}}"#.utf8)
        let result = try CoreMessages.result(of: BoardView.self, from: line)
        #expect(result == BoardView.Result(board: "pow/cc-app", revision: "0123456789abcdef", unchanged: true))
        #expect(result.view == nil)
    }

    @Test func theFixturesViewReadsAsItsTypes() throws {
        let result = try CoreMessages.result(of: BoardView.self, from: ProtocolFiles.fixture("board.view.result"))
        let view = try #require(result.view)
        #expect(view.status == .paused)
        #expect(view.counts?.inProgress == 3)
        #expect(view.inProgress?.rows.map(\.grant) == [
            .granted(
                expires: "2026-12-12T02:30:00.000Z",
                zones: BoardView.Rows(
                    rows: [BoardView.GrantZone(id: "release", mode: .write, expires: "2026-12-11T19:30:00.000Z")], leftOut: 0)),
            .noGrant,
            .unread,
        ])
        #expect(view.todo?.rows.first?.priority == .high)
        #expect(view.requests?.rows.first?.zoneName == "Release and signing")
        // The ids of the requests the list left out (CC-7).
        #expect(view.requests?.leftOutIds == ["REQ-3", "REQ-2"])
        #expect(view.requests?.namesEveryRow == true)
        #expect(view.inReview?.leftOutIds == nil)
        #expect(view.zones?.rows.first?.defaultPolicy == .deny)
        #expect(view.plans?.rows.first?.counts.items == 14)
        // What happened (CC-32).
        #expect(view.events?.rows.map(\.kind) == [.sentBack, .approved, .canceled])
        #expect(view.events?.rows[1] == BoardView.Event(
            t: "2026-12-11T18:36:12.000Z", kind: .approved, taskId: "CC-12", taskTitle: "The Studio window",
            zoneName: "Release and signing", mode: .write))
        #expect(view.events?.rows[2].taskTitle == nil)
        #expect(view.events?.leftOut == 1)
        // CC-35: the signals of the board's task facts on a task In Review.
        #expect(view.inReview?.rows.first?.signals == [.merged])
    }

    @Test func aSignalThisAppDoesNotKnowFailsTheAnswer() {
        let line = Data(
            #"{"id":3,"result":{"board":"pow/cc-app","revision":"0123456789abcdef","view":{"board":"pow/cc-app","status":"ok","in_review":{"rows":[{"id":"CC-1","title":"One","signals":["stale"]}],"left_out":0}}}}"#
                .utf8)
        #expect(throws: (any Error).self) { try CoreMessages.result(of: BoardView.self, from: line) }
    }

    @Test func aGrantInAStateThisAppDoesNotKnowFailsTheAnswer() {
        let line = Data(
            #"{"id":3,"result":{"board":"pow/cc-app","revision":"0123456789abcdef","view":{"board":"pow/cc-app","status":"ok","in_progress":{"rows":[{"id":"CC-1","title":"One","grant":{"state":"lapsed"}}],"left_out":0}}}}"#
                .utf8)
        #expect(throws: (any Error).self) { try CoreMessages.result(of: BoardView.self, from: line) }
    }

    @Test func thePollPublishesABoardsViewOnlyWhenItsRevisionChanges() async throws {
        let core = ScriptedCore()
        let poller = BoardViewPoller(core: core, interval: .milliseconds(20))
        let log = ChangeLog(poller)
        await poller.windowOpened()
        try await log.waitUntil(within: waitLimit) { $0.count == 1 }
        // Rounds go on, each naming the revision held, and publish nothing. Three more rounds,
        // however long a loaded runner takes to run them, then time for a view to arrive.
        let rounds = ContinuousClock.now + waitLimit
        while core.revisionsAsked.count <= 3 {
            try #require(ContinuousClock.now < rounds, "the rounds stopped: \(core.revisionsAsked)")
            try await Task.sleep(for: .milliseconds(20))
        }
        // A fixed wait, for nothing to happen in it: no view arrives.
        try await Task.sleep(for: .milliseconds(200))
        #expect(log.views.map(\.revision) == ["0000000000000001"])
        #expect(core.revisionsAsked.dropFirst().allSatisfy { $0 == "0000000000000001" })
        #expect(core.revisionsAsked.count > 3)

        core.set(revision: "0000000000000002", status: "ok")
        try await log.waitUntil(within: waitLimit) { $0.count == 2 }
        // A fixed wait, for nothing to happen in it: no third view arrives.
        try await Task.sleep(for: .milliseconds(200))
        #expect(log.views.map(\.revision) == ["0000000000000001", "0000000000000002"])
        #expect(log.views.last?.view.status == .ok)

        core.removeBoard()
        let deadline = ContinuousClock.now + waitLimit
        while log.all.last != .removed(board: "pow/cc-app") {
            try #require(ContinuousClock.now < deadline, "never removed: \(log.all)")
            try await Task.sleep(for: .milliseconds(20))
        }
        await poller.windowClosed()
        let asked = core.revisionsAsked.count
        // A fixed wait, for nothing to happen in it: no round asks once the window has closed.
        try await Task.sleep(for: .milliseconds(200))
        #expect(core.revisionsAsked.count == asked)
        #expect(log.all.count == 3)

        // Each round said first that the window is open, and the close said last that it is not.
        var saidOpen = false
        for call in core.calls {
            if call == "\(ReaderVisible.name) true" { saidOpen = true }
            if call == BoardsStatus.name {
                #expect(saidOpen, "a round asked before it said the window is open: \(core.calls)")
                saidOpen = false
            }
        }
        #expect(core.calls.filter { $0 == BoardsStatus.name }.count > 3)
        #expect(core.visibles.last == false)
        #expect(core.visibles.dropLast().allSatisfy { $0 })
    }

    @Test func followingPollsWithNoWindowAndSaysSoBeforeEachRound() async throws {
        let core = ScriptedCore()
        let poller = BoardViewPoller(core: core, interval: .milliseconds(20), followInterval: .milliseconds(20))
        let log = ChangeLog(poller)
        await poller.follow(true)
        try await log.waitUntil(within: waitLimit) { $0.count == 1 }
        let rounds = ContinuousClock.now + waitLimit
        while core.calls.filter({ $0 == BoardsStatus.name }).count < 3 {
            try #require(ContinuousClock.now < rounds, "the rounds stopped: \(core.calls)")
            try await Task.sleep(for: .milliseconds(20))
        }
        // Each round says first that the app follows, and never that a window is open.
        var saidFollow = false
        for call in core.calls {
            if call == "\(ReaderFollow.name) true" { saidFollow = true }
            if call == BoardsStatus.name {
                #expect(saidFollow, "a round asked before it said the app follows: \(core.calls)")
                saidFollow = false
            }
        }
        #expect(core.visibles.isEmpty)

        // A window opens and closes: its rounds say both, and following goes on after it.
        await poller.windowOpened()
        try await log.waitUntil(within: waitLimit) { $0.count == 2 }
        await poller.windowClosed()
        #expect(core.visibles.first == true && core.visibles.last == false, "\(core.calls)")
        let close = try #require(core.calls.lastIndex(of: "\(ReaderVisible.name) false"))
        // Following goes on: it says so again, then a round asks.
        let after = ContinuousClock.now + waitLimit
        while true {
            let since = Array(core.calls[(close + 1)...])
            if let said = since.firstIndex(of: "\(ReaderFollow.name) true"), since[(said + 1)...].contains(BoardsStatus.name) { break }
            try #require(ContinuousClock.now < after, "following stopped with the window: \(core.calls)")
            try await Task.sleep(for: .milliseconds(20))
        }

        // Off: the poll stops, and the core is told last.
        await poller.follow(false)
        let stopped = core.calls.count
        // A fixed wait, for nothing to happen in it: no round asks once following is off.
        try await Task.sleep(for: .milliseconds(200))
        #expect(core.calls.count == stopped)
        #expect(core.calls.last { $0.hasPrefix("reader.") } == "\(ReaderFollow.name) false")
    }

    @Test func followingOffWhileAWindowIsOpenIsSaidAtOnce() async throws {
        let core = ScriptedCore()
        let poller = BoardViewPoller(core: core, interval: .milliseconds(20), followInterval: .milliseconds(20))
        let log = ChangeLog(poller)
        await poller.follow(true)
        await poller.windowOpened()
        try await log.waitUntil(within: waitLimit) { !$0.isEmpty }
        await poller.follow(false)
        #expect(core.calls.contains("\(ReaderFollow.name) false"))
        await poller.windowClosed()
        let closed = core.calls.count
        // A fixed wait, for nothing to happen in it: no round asks once the window has closed.
        try await Task.sleep(for: .milliseconds(200))
        #expect(core.calls.count == closed, "\(core.calls)")
        #expect(core.calls.last { $0.hasPrefix("reader.") } == "\(ReaderVisible.name) false")
    }

    @Test func aWindowOpenedAgainPublishesEveryViewAgain() async throws {
        let core = ScriptedCore()
        let poller = BoardViewPoller(core: core, interval: .milliseconds(20))
        let log = ChangeLog(poller)
        await poller.windowOpened()
        try await log.waitUntil(within: waitLimit) { $0.count == 1 }
        await poller.windowClosed()
        await poller.windowOpened()
        try await log.waitUntil(within: waitLimit) { $0.count == 2 }
        await poller.windowClosed()
        #expect(log.views.map(\.revision) == ["0000000000000001", "0000000000000001"])
    }

    @Test func aBoardUnpairedWhileNoWindowWasOpenIsReportedRemovedWhenOneOpens() async throws {
        let core = ScriptedCore(boards: ["pow/cc-app", "pow/other"])
        let poller = BoardViewPoller(core: core, interval: .milliseconds(20))
        let log = ChangeLog(poller)
        await poller.windowOpened()
        try await log.waitUntil(within: waitLimit) { $0.count == 2 }
        await poller.windowClosed()

        core.removeBoard("pow/other")
        await poller.windowOpened()
        try await log.waitForChanges(within: waitLimit) { $0.count == 4 }
        // Rounds go on, and report nothing more: a fixed wait, for nothing to happen in it.
        try await Task.sleep(for: .milliseconds(200))
        await poller.windowClosed()
        #expect(log.views.map(\.view.board) == ["pow/cc-app", "pow/other", "pow/cc-app"])
        #expect(log.all.count == 4)
        #expect(log.all.last == .removed(board: "pow/other"))
    }

    @Test func eachRoundPublishesTheBoardsTheCoreHolds() async throws {
        let core = ScriptedCore(boards: ["pow/cc-app", "pow/other"])
        let poller = BoardViewPoller(core: core, interval: .milliseconds(20))
        let holdings = HoldingsLog(poller)
        await poller.windowOpened()
        try await holdings.waitUntil(within: waitLimit) { $0.count >= 2 }
        #expect(holdings.all.allSatisfy { $0 == ["pow/cc-app", "pow/other"] })
        // The core holds one board no more: the next round says so, and the rounds after it too.
        core.removeBoard("pow/other")
        try await holdings.waitUntil(within: waitLimit) { $0.suffix(2) == [["pow/cc-app"], ["pow/cc-app"]] }
        await poller.windowClosed()
    }

    @Test func aReadIsSaidOverOnceARoundFindsItsViewNotUpdatingChangedOrNot() async throws {
        let core = ScriptedCore()
        let poller = BoardViewPoller(core: core, interval: .milliseconds(20))
        let log = ChangeLog(poller)
        await poller.windowOpened()
        try await log.waitUntil(within: waitLimit) { $0.count == 1 }

        // A read under way: the wait goes on through every round that finds it updating.
        core.set(revision: "0000000000000002", status: "updating")
        try await log.waitUntil(within: waitLimit) { $0.count == 2 }
        let ended = Ended()
        let wait = Task { await poller.readEnded("pow/cc-app"); ended.mark() }
        // A fixed wait, for nothing to happen in it: the wait does not end while the read runs.
        try await Task.sleep(for: .milliseconds(200))
        #expect(!ended.isMarked)
        // It ends as the last one did: the view, and its revision, are those before it.
        core.set(revision: "0000000000000001", status: "ok")
        await wait.value
        // The round published the view before it ended the wait; the log reads what is
        // published on a task of its own.
        try await log.waitUntil(within: waitLimit) { $0.count == 3 }
        #expect(log.views.map(\.revision) == ["0000000000000001", "0000000000000002", "0000000000000001"])

        // A read over before any round saw it under way: nothing is published, and the next
        // round says it is over all the same.
        await poller.readEnded("pow/cc-app")
        #expect(log.views.count == 3)
        // A board the core no longer holds has no read to wait for.
        core.removeBoard()
        await poller.readEnded("pow/cc-app")
        await poller.windowClosed()
        // While no window is open, at once.
        await poller.readEnded("pow/cc-app")
    }

    @Test func theCoreTakesTheWindowsEventsInTheOrderTheyCame() async throws {
        // The core is slow to take the forward: the close waits for it, so the core ends
        // up told the window is closed.
        let core = ScriptedCore(forwardTakes: .milliseconds(300))
        let poller = BoardViewPoller(core: core, interval: .milliseconds(20))
        let log = ChangeLog(poller)
        await poller.windowOpened()
        try await log.waitUntil(within: waitLimit) { $0.count == 1 }
        let forward = Task { await poller.windowCameForward() }
        try await core.waitForAForward(within: waitLimit)
        await poller.windowClosed()
        await forward.value
        #expect(core.calls.contains("\(ReaderVisible.name) true forward"))
        #expect(core.visibles.last == false)
        #expect(core.visibles.dropLast().allSatisfy { $0 })
    }
}

/// Every test here runs the real core against the stub board, so they run one at a time.
@Suite(.serialized) struct BoardReaderTests {
    func makeSupervisor(_ stub: StubBoard) throws -> CoreSupervisor {
        let board = stub.credential
        let executable = try #require(Fixtures.realCore)
        return CoreSupervisor(
            policy: CoreSupervisor.Policy(startTimeout: .seconds(20)), boards: { [board] }, now: { ContinuousClock.now }
        ) { CoreProcess(executable: executable) }
    }

    /// Asks for the board's view every 100 ms until `done` holds.
    func waitForView(
        _ core: some CoreCalling, _ board: String, within limit: Duration = waitLimit,
        until done: (BoardView.Snapshot) -> Bool
    ) async throws -> (view: BoardView.Snapshot, revision: String) {
        let deadline = ContinuousClock.now + limit
        while true {
            let answer = try await core.boardView(board, timeout: .seconds(20))
            if let view = answer.view, done(view) { return (view, answer.revision) }
            try #require(ContinuousClock.now < deadline, "the view never got there: \(answer)")
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func theTypedCallsReadTheBoardThroughTheRealCore() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let supervisor = try makeSupervisor(stub)
        await supervisor.start()

        #expect(try await supervisor.refreshBoard(stub.board, timeout: .seconds(20)) == .hidden)
        #expect(try await supervisor.readerVisible(true) == true)
        let (view, revision) = try await waitForView(supervisor, stub.board) { $0.isRead }
        #expect(view.board == "pow/cc-app")
        #expect(view.lastOkAt != nil)
        #expect(view.counts == BoardView.Counts(triage: 0, todo: 1, inProgress: 2, inReview: 1, done: 1, canceled: 0))
        #expect(view.inProgress?.rows.map(\.id) == ["CC-3", "CC-2"])
        #expect(view.inProgress?.rows.last?.grant != .noGrant)
        #expect(view.inProgress?.rows.first?.grant == .noGrant)
        #expect(view.inReview?.rows.map(\.title) == ["The window"])
        #expect(view.todo?.rows.first?.priority == .high)
        #expect(view.requests?.rows.first?.zoneName == "The core")
        #expect(view.requests?.rows.first?.taskTitle == "The reader")
        #expect(view.zones?.rows.first?.pathCount == 1)
        #expect(view.plans?.rows.first?.currentPhase == "The reader")

        // Asked with the revision it holds, the app gets no view.
        let again = try await supervisor.boardView(stub.board, holding: revision)
        #expect(again == BoardView.Result(board: "pow/cc-app", revision: revision, unchanged: true))
        // Read moments ago: a refresh reads nothing more.
        #expect(try await supervisor.refreshBoard(stub.board) == .tooSoon)
        await #expect(
            throws: CoreProcess.Failure.refused(
                CoreError(code: .invalidParams, message: "$.params.forward is true only with visible."))
        ) { try await supervisor.readerVisible(false, forward: true) }
        await #expect(
            throws: CoreProcess.Failure.refused(CoreError(code: .unknownBoard, message: "This core holds no key for pow/other."))
        ) { try await supervisor.boardView("pow/other") }

        #expect(try await supervisor.readerVisible(false) == false)
        #expect(try await supervisor.refreshBoard(stub.board) == .hidden)
        let requests = try await stub.requests()
        #expect(!requests.isEmpty)
        #expect(requests.allSatisfy { $0.method == "GET" })
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
    }

    /// Following with no window (CC-6): the core reads the board once, then its events feed
    /// every 30 seconds, and reads again only the task a board-written event names.
    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func followingWithNoWindowReadsTheFeedAndTheTaskAnEventNames() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let supervisor = try makeSupervisor(stub)
        await supervisor.start()

        #expect(try await supervisor.readerFollow(true) == true)
        let (first, _) = try await waitForView(supervisor, stub.board) { $0.status == .ok && $0.lastOkAt != nil }
        #expect(first.counts == BoardView.Counts(triage: 0, todo: 1, inProgress: 2, inReview: 1, done: 1, canceled: 0))
        #expect(first.requests?.total == 1)
        #expect(try await supervisor.refreshBoard(stub.board) == .hidden)

        try await stub.move(task: "CC-5", to: "In Review")
        let (moved, _) = try await waitForView(supervisor, stub.board, within: .seconds(45)) { $0.counts?.inReview == 2 }
        #expect(moved.counts?.todo == 0)
        #expect(moved.inReview?.rows.map(\.id).contains("CC-5") == true)
        let paths = try await stub.requests().map(\.path)
        #expect(paths.contains { $0.hasPrefix("/v1/pow/cc-app/events") })
        #expect(paths.filter { $0 == "/v1/pow/cc-app/tasks/CC-5" }.count == 1)
        #expect(paths.filter { $0 == "/v1/pow/cc-app/tasks" }.count == 1)
        #expect(!paths.contains { $0.hasSuffix("/zones") || $0.hasSuffix("/plans") })

        // The key stops working: not paired any more, and nothing more is read.
        try await stub.set("revoke", true)
        let (gone, _) = try await waitForView(supervisor, stub.board, within: .seconds(45)) { $0.status == .notPaired }
        #expect(gone.counts == moved.counts)
        let sent = try await stub.requests().count
        // A fixed wait, for nothing to happen in it: the core sends the board nothing more.
        try await Task.sleep(for: .seconds(2))
        #expect(try await stub.requests().count == sent)
        #expect(try await stub.requests().allSatisfy { $0.method == "GET" })
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
    }

    /// A board that cannot be reached while the core follows keeps its last counts and the
    /// time of its last good read, and recovers on its own.
    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func followingABoardThatCannotBeReachedKeepsItsCountsAndRecovers() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let supervisor = try makeSupervisor(stub)
        await supervisor.start()

        #expect(try await supervisor.readerFollow(true) == true)
        let (good, _) = try await waitForView(supervisor, stub.board) { $0.status == .ok && $0.lastOkAt != nil }
        try await stub.set("down", true)
        let (down, _) = try await waitForView(supervisor, stub.board, within: .seconds(45)) { $0.status == .unreachable }
        #expect(down.counts == good.counts)
        #expect(down.lastOkAt == good.lastOkAt)
        try await stub.set("down", false)
        let (back, _) = try await waitForView(supervisor, stub.board, within: .seconds(45)) { $0.status == .ok }
        #expect(back.counts == good.counts)
        #expect(back.lastOkAt != good.lastOkAt)
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
    }

    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func theTwoSecondPollPublishesABoardsViewWhenItChangesAndOnlyThen() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let supervisor = try makeSupervisor(stub)
        await supervisor.start()
        let core = RecordingCore(supervisor)
        let poller = BoardViewPoller(core: core)
        let log = ChangeLog(poller)

        await poller.windowOpened()
        try await log.waitUntil(within: .seconds(30)) { $0.last?.view.isRead == true }
        // The first full read started before its view was published.
        let firstRead = ContinuousClock.now
        let read = log.views.count

        // Nothing changes on the board: the rounds go on, every 2 seconds, and publish nothing.
        // Three more rounds, however long a loaded runner takes to run them.
        let before = core.times(of: BoardView.name).count
        let more = ContinuousClock.now + .seconds(30)
        while core.times(of: BoardView.name).count < before + 3 {
            try #require(ContinuousClock.now < more, "the rounds stopped: \(core.methods)")
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(log.views.count == read)
        let rounds = core.times(of: BoardView.name)
        #expect(rounds.count >= 4)
        for (earlier, later) in zip(rounds, rounds.dropFirst()) {
            #expect(later - earlier >= .milliseconds(1990))
            #expect(later - earlier < .seconds(4))
        }
        // Each view published has a revision other than the one before it.
        let revisions = log.views.map(\.revision)
        #expect(zip(revisions, revisions.dropFirst()).allSatisfy { $0 != $1 })

        // A title changed on the board shows once a refresh reads it, 20 seconds after the first read.
        try await stub.patchTitle(task: "CC-3", title: "The reader, renamed")
        // A wait for a time, not for something to happen: the core refuses a refresh within
        // 20 seconds of the start of its last read, and that read started before firstRead.
        try await Task.sleep(until: firstRead + .seconds(21), clock: .continuous)
        #expect(try await poller.refresh(stub.board) == .reading)
        // 15 s, not `waitLimit`: the reader's own full read comes a minute after the first, and
        // would show the title too. Ending well before it, the wait proves the refresh read it.
        try await log.waitUntil(within: .seconds(15)) { views in
            views.last?.view.status == .ok && views.last?.view.inProgress?.rows.first?.title == "The reader, renamed"
        }

        // The window closes: the poll stops, and the core reads the board no more.
        await poller.windowClosed()
        #expect(core.methods.last == ReaderVisible.name)
        #expect(try await supervisor.refreshBoard(stub.board) == .hidden)
        let asked = core.methods.count
        let sent = try await stub.requests().count
        // A fixed wait, for nothing to happen in it: no round asks, and the core reads nothing.
        try await Task.sleep(for: .seconds(3))
        #expect(core.methods.count == asked)
        #expect(try await stub.requests().count == sent)
        #expect(try await stub.requests().allSatisfy { $0.method == "GET" })
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
    }
}
