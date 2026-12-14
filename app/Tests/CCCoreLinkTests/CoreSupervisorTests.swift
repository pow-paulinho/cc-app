import Foundation
import Testing
@testable import CCCoreLink

/// A stand-in core that answers like the real one, and writes to a log what it went
/// through: "launch" each time it starts, then the method of each request it reads with
/// the number of boards the request names. The log's path is written into the script,
/// since a core gets no arguments and only the filtered environment.
struct SupervisedCore {
    let executable: URL
    let log: URL

    /// `onLaunch` runs as the stand-in starts. `onRequest` runs for each request before
    /// its answer, with `$method` set, and can exit to crash it; `afterAnswer` runs once
    /// the answer is written. The answers are printf formats, `%s` the request's id.
    init(
        onLaunch: String = "", onRequest: String = "", afterAnswer: String = "",
        helloAnswer: String? = nil, boardsAnswer: String? = nil
    ) throws {
        log = try Fixtures.file("log.txt", "")
        let hello = helloAnswer ?? #"{"id":%s,"result":{"name":"stand-in","version":"1.0.0","protocol":1}}"#
        let boards = boardsAnswer ?? #"{"id":%s,"result":{"boards":[]}}"#
        executable = try Fixtures.fakeCore(#"""
            log='\#(log.path)'
            echo launch >> "$log"
            \#(onLaunch)
            while IFS= read -r line; do
              method=$(printf '%s\n' "$line" | sed -n 's/.*"method":"\([a-z.]*\)".*/\1/p')
              id=$(printf '%s\n' "$line" | sed -n 's/^{"id":\([0-9]*\),.*/\1/p')
              boards=$(printf '%s\n' "$line" | grep -o '"tenant"' | wc -l | tr -d ' ')
              echo "$method $boards" >> "$log"
              \#(onRequest)
              case "$method" in
                hello) printf '\#(hello)\n' "$id" ;;
                boards.set) printf '\#(boards)\n' "$id" ;;
                *) printf '{"id":%s,"result":{"boards":[]}}\n' "$id" ;;
              esac
              \#(afterAnswer)
            done
            """#)
    }

    var lines: [String] {
        get throws { try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init) }
    }

    var launches: Int {
        get throws { try lines.filter { $0 == "launch" }.count }
    }
}

/// Whether Foundation hears a core's exit as it happens. On Linux it hears it only once
/// every process the core left behind has exited too.
let foundationHearsAnExitAsItHappens: Bool = {
    #if os(macOS)
    return true
    #else
    return false
    #endif
}()

/// Every core a supervisor made, in order.
final class MadeCores: @unchecked Sendable {
    private let lock = NSLock()
    private var cores: [CoreProcess] = []

    func add(_ core: CoreProcess) -> CoreProcess {
        lock.lock()
        defer { lock.unlock() }
        cores.append(core)
        return core
    }

    var first: CoreProcess? {
        lock.lock()
        defer { lock.unlock() }
        return cores.first
    }
}

/// The clock that counts restarts, moved by the test alone.
final class ManualClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant = ContinuousClock.now

    func now() -> ContinuousClock.Instant {
        lock.lock()
        defer { lock.unlock() }
        return instant
    }

    func advance(by duration: Duration) {
        lock.lock()
        instant += duration
        lock.unlock()
    }
}

/// Every state a supervisor goes through, in order.
final class StateLog: @unchecked Sendable {
    private let lock = NSLock()
    private var states: [CoreSupervisor.State] = []

    init(_ supervisor: CoreSupervisor) {
        Task {
            for await state in supervisor.states {
                append(state)
            }
        }
    }

    private func append(_ state: CoreSupervisor.State) {
        lock.lock()
        states.append(state)
        lock.unlock()
    }

    var all: [CoreSupervisor.State] {
        lock.lock()
        defer { lock.unlock() }
        return states
    }

    var readyCount: Int { all.filter { if case .ready = $0 { true } else { false } }.count }

    /// Waits until the supervisor has been ready `count` times in all.
    func waitUntilReady(times count: Int = 1, within limit: Duration = .seconds(10)) async throws {
        let deadline = ContinuousClock.now + limit
        while readyCount < count {
            try #require(ContinuousClock.now < deadline, "ready \(readyCount) times, not \(count): \(all)")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Waits until the supervisor gives up, and returns why.
    func waitForFailure(within limit: Duration = .seconds(10)) async throws -> String {
        let deadline = ContinuousClock.now + limit
        while true {
            if case .failed(let reason)? = all.last { return reason }
            try #require(ContinuousClock.now < deadline, "never failed: \(all)")
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Every test here starts processes, so they run one at a time.
@Suite(.serialized) struct CoreSupervisorTests {
    let board = BoardCredential(
        tenant: "pow", repo: "cc-app", base: "https://dash.commitcycle.com", key: "ccm_stand_in_not_a_key")

    func makeSupervisor(_ core: SupervisedCore, clock: ManualClock = ManualClock()) -> CoreSupervisor {
        let board = board
        return CoreSupervisor(
            policy: CoreSupervisor.Policy(startTimeout: .seconds(5)), boards: { [board] }, now: { clock.now() }
        ) { CoreProcess(executable: core.executable) }
    }

    @Test func afterEveryStartTheCoreHearsBoardsSetBeforeAnyOtherRequest() async throws {
        // The first core crashes on boards.status; the one started after it answers.
        let marker = try Fixtures.directory().appendingPathComponent("crashed")
        let core = try SupervisedCore(onRequest: """
            if [ "$method" = boards.status ] && [ ! -e '\(marker.path)' ]; then : > '\(marker.path)'; exit 3; fi
            """)
        let supervisor = makeSupervisor(core)
        let states = StateLog(supervisor)
        // Asked before the core is ready, the request waits for it.
        await supervisor.start()
        await #expect(throws: CoreProcess.Failure.ended(status: 3)) {
            try await supervisor.call(BoardsStatus.self, nil, timeout: .seconds(5))
        }
        let status = try await supervisor.call(BoardsStatus.self, nil, timeout: .seconds(5))
        #expect(status.boards.isEmpty)
        try await states.waitUntilReady(times: 2)
        #expect(try core.lines == [
            "launch", "boards.set 1", "hello 0", "boards.status 0",
            "launch", "boards.set 1", "hello 0", "boards.status 0",
        ])
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
    }

    @Test func aCoreThatKeepsCrashingIsStartedThreeTimesMoreThenTheErrorIsShown() async throws {
        let core = try SupervisedCore(onLaunch: #"echo 'cc-core: something broke' >&2; exit 3"#)
        let supervisor = makeSupervisor(core)
        let states = StateLog(supervisor)
        await supervisor.start()
        let reason = try await states.waitForFailure()
        #expect(reason.contains("status 3"))
        #expect(reason.contains("cc-core: something broke"))
        #expect(reason.contains("started again 3 times in a minute"))
        #expect(try core.launches == 4)
        // Nothing starts it again on its own, and requests fail with the reason. A fixed wait,
        // for nothing to happen in it.
        try await Task.sleep(for: .milliseconds(300))
        #expect(try core.launches == 4)
        await #expect(throws: CoreSupervisor.Failure.failed(reason)) {
            try await supervisor.call(BoardsStatus.self, nil)
        }
        #expect(states.all.filter { if case .starting = $0 { true } else { false } } == [
            .starting(restart: 0), .starting(restart: 1), .starting(restart: 2), .starting(restart: 3),
        ])
    }

    @Test func restartsAreCountedOverTheLastMinute() async throws {
        // Every core crashes on boards.status. The clock moves only when the test moves it.
        let clock = ManualClock()
        let core = try SupervisedCore(onRequest: #"[ "$method" = boards.status ] && exit 3"#)
        let supervisor = makeSupervisor(core, clock: clock)
        let states = StateLog(supervisor)
        await supervisor.start()
        try await states.waitUntilReady()
        // Three crashes, 15 seconds apart: three restarts, at 0, 15 and 30 seconds.
        for crash in 1...3 {
            _ = try? await supervisor.call(BoardsStatus.self, nil)
            try await states.waitUntilReady(times: crash + 1)
            clock.advance(by: .seconds(15))
        }
        // At 65 seconds the restart at 0 is more than a minute old: one more is allowed.
        clock.advance(by: .seconds(20))
        _ = try? await supervisor.call(BoardsStatus.self, nil)
        try await states.waitUntilReady(times: 5)
        // Restarts at 15, 30 and 65 seconds are all within the minute: no fourth.
        _ = try? await supervisor.call(BoardsStatus.self, nil)
        let reason = try await states.waitForFailure()
        #expect(reason.contains("status 3"))
        #expect(try core.launches == 5)
    }

    @Test func aCoreThatRefusesTheAppsProtocolIsNotStartedAgain() async throws {
        let core = try SupervisedCore(helloAnswer: #"{"id":%s,"error":{"code":"protocol_mismatch","message":"This core speaks protocol 2 and the app speaks 1: the app and its core come from different builds."}}"#)
        let supervisor = makeSupervisor(core)
        let states = StateLog(supervisor)
        await supervisor.start()
        let reason = try await states.waitForFailure()
        #expect(reason == "The core refused this app: This core speaks protocol 2 and the app speaks 1: the app and its core come from different builds.")
        // A fixed wait, for nothing to happen in it: no second launch.
        try await Task.sleep(for: .milliseconds(300))
        #expect(try core.launches == 1)
    }

    @Test func aCoreThatAnswersAnotherProtocolIsNotStartedAgain() async throws {
        let core = try SupervisedCore(helloAnswer: #"{"id":%s,"result":{"name":"stand-in","version":"9.0.0","protocol":2}}"#)
        let supervisor = makeSupervisor(core)
        let states = StateLog(supervisor)
        await supervisor.start()
        let reason = try await states.waitForFailure()
        #expect(reason == "The core speaks protocol 2 and this app 1: they come from different builds.")
        // A fixed wait, for nothing to happen in it: no second launch.
        try await Task.sleep(for: .milliseconds(300))
        #expect(try core.launches == 1)
    }

    /// Ways a core can refuse the app, each with the reason the supervisor gives.
    static let refusals: [(name: String, hello: String?, boards: String?, reason: String)] = [
        ("protocol_mismatch",
         #"{"id":%s,"error":{"code":"protocol_mismatch","message":"This core speaks protocol 2 and the app speaks 1."}}"#,
         nil, "The core refused this app: This core speaks protocol 2 and the app speaks 1."),
        ("another protocol", #"{"id":%s,"result":{"name":"stand-in","version":"9.0.0","protocol":2}}"#, nil,
         "The core speaks protocol 2 and this app 1: they come from different builds."),
        ("refused boards", nil,
         #"{"id":%s,"error":{"code":"invalid_params","message":"$.params.boards[0].key is not in the expected form."}}"#,
         "The core refused the boards: $.params.boards[0].key is not in the expected form."),
    ]

    /// A core that refuses and exits straight away, as one from another build may: its exit
    /// is heard only once the refusal has been read, so it is given up on, not restarted.
    /// Before, the exit could win the race and start it again, in most runs.
    @Test(arguments: 0..<3)
    func aCoreThatRefusesAndExitsAtOnceIsNotStartedAgain(_ index: Int) async throws {
        let refusal = Self.refusals[index]
        for run in 1...8 {
            let core = try SupervisedCore(
                afterAnswer: #"[ "$method" = hello ] && exit 0"#, helloAnswer: refusal.hello, boardsAnswer: refusal.boards)
            let supervisor = makeSupervisor(core)
            let states = StateLog(supervisor)
            await supervisor.start()
            let reason = try await states.waitForFailure()
            #expect(reason == refusal.reason, "\(refusal.name), run \(run)")
            // A fixed wait, for nothing to happen in it: no second launch.
            try await Task.sleep(for: .milliseconds(300))
            #expect(try core.launches == 1, "\(refusal.name), run \(run)")
            #expect(states.all.last == .failed(refusal.reason), "\(refusal.name), run \(run)")
        }
    }

    /// The first core answers hello only after its exit is on record, from a process it
    /// left holding its output: it is never ready, and a request made meanwhile is
    /// answered by the next core. The stand-in's answer waits for the test to see the
    /// exit. Only on macOS: Foundation on Linux hears an exit once every process the
    /// core left has exited too, so there the exit is never on record first.
    @Test(.enabled(if: foundationHearsAnExitAsItHappens, "Foundation on Linux hears an exit only once the processes it left have exited"))
    func aCoreThatAnswersAfterItHasExitedIsNotReady() async throws {
        let core = try SupervisedCore(onRequest: #"""
            if [ "$method" = hello ] && [ ! -e "$log.once" ]; then
              touch "$log.once"
              ( waited=0
                while [ ! -e "$log.go" ] && [ "$waited" -lt 1000 ]; do sleep 0.01; waited=$((waited + 1)); done
                printf '{"id":%s,"result":{"name":"stand-in","version":"1.0.0","protocol":1}}\n' "$id" ) &
              exit 0
            fi
            """#)
        let made = MadeCores()
        let board = board
        let supervisor = CoreSupervisor(
            policy: CoreSupervisor.Policy(startTimeout: .seconds(5)), boards: { [board] }, now: { ContinuousClock.now }
        ) { made.add(CoreProcess(executable: core.executable)) }
        let states = StateLog(supervisor)
        await supervisor.start()
        async let answer = supervisor.call(BoardsStatus.self, nil, timeout: .seconds(10))
        let deadline = ContinuousClock.now + .seconds(5)
        while made.first?.terminationStatus == nil {
            try #require(ContinuousClock.now < deadline, "the first core's exit was never heard")
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(FileManager.default.createFile(atPath: core.log.path + ".go", contents: nil))
        #expect(try await answer.boards.isEmpty)
        try await states.waitUntilReady()
        #expect(try core.launches == 2)
        #expect(states.readyCount == 1)
        #expect(Array(states.all.prefix(2)) == [.starting(restart: 0), .starting(restart: 1)])
        supervisor.stopAndWait(timeout: .seconds(1))
    }

    /// A timeout of any length is held between 100 ms and 60 s, before any arithmetic.
    @Test func aTimeoutOfAnyLengthIsHeldBetween100MsAnd60s() async throws {
        #expect(CoreProcess.milliseconds(.seconds(Int.max)) == 60_000)
        #expect(CoreProcess.milliseconds(.seconds(Int.min)) == 100)
        #expect(CoreProcess.milliseconds(.seconds(59) + .milliseconds(999)) == 59_999)
        #expect(CoreProcess.milliseconds(.milliseconds(-1_500)) == 100)
        // While the core starts, the request waits for it, within the timeout it was held to.
        let core = try SupervisedCore()
        let supervisor = makeSupervisor(core)
        await supervisor.start()
        let answer = try await supervisor.call(BoardsStatus.self, nil, timeout: .seconds(Int.max))
        #expect(answer.boards.isEmpty)
        supervisor.stopAndWait(timeout: .seconds(1))
    }

    @Test func stoppedByTheAppTheCoreExitsWithinASecondAndIsNotStartedAgain() async throws {
        let core = try SupervisedCore()
        let supervisor = makeSupervisor(core)
        let states = StateLog(supervisor)
        await supervisor.start()
        try await states.waitUntilReady()
        let started = ContinuousClock.now
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
        #expect(ContinuousClock.now - started < .seconds(1))
        // A fixed wait, for nothing to happen in it: no second launch.
        try await Task.sleep(for: .milliseconds(300))
        #expect(try core.launches == 1)
        #expect(states.all.last == .stopped)
        await #expect(throws: CoreSupervisor.Failure.stopped) { try await supervisor.call(BoardsStatus.self, nil) }
    }

    @Test func aRequestWaitsForTheCoreOnlyAsLongAsItStates() async throws {
        // A core that never answers boards.set never becomes ready.
        let core = try SupervisedCore(onRequest: #"[ "$method" = boards.set ] && exec cat > /dev/null"#)
        let supervisor = makeSupervisor(core)
        await supervisor.start()
        let started = ContinuousClock.now
        await #expect(throws: CoreSupervisor.Failure.notReady) {
            try await supervisor.call(BoardsStatus.self, nil, timeout: .milliseconds(300))
        }
        #expect(ContinuousClock.now - started < .seconds(2))
        supervisor.stopAndWait(timeout: .seconds(1))
    }

    @Test(.enabled(if: Fixtures.realCore != nil, "set CC_CORE_BIN to the compiled core"))
    func theRealCoreTakesTheBoardsAndReportsThemWithoutTheirKeys() async throws {
        // A board on this machine's loopback, where nothing answers.
        let board = BoardCredential(tenant: "pow", repo: "cc-app", base: "http://127.0.0.1:9", key: "ccm_stand_in_not_a_key")
        let executable = try #require(Fixtures.realCore)
        let supervisor = CoreSupervisor(
            policy: CoreSupervisor.Policy(startTimeout: .seconds(20)), boards: { [board] }, now: { ContinuousClock.now }
        ) { CoreProcess(executable: executable) }
        let states = StateLog(supervisor)
        await supervisor.start()
        try await states.waitUntilReady(within: .seconds(30))
        guard case .ready(let hello)? = states.all.last else {
            Issue.record("not ready: \(states.all)")
            return
        }
        #expect(hello.name == "cc-core")
        // The board, without its key. The core also reads the service's /health on
        // boards.set, and once its retries find nothing there, the board is unreachable.
        let status = try await supervisor.call(BoardsStatus.self, nil)
        let held = try #require(status.boards.first)
        #expect(status.boards.count == 1)
        #expect(held.board == "pow/cc-app")
        #expect(held.base == "http://127.0.0.1:9")
        #expect([.unchecked, .unreachable].contains(held.status))
        let started = ContinuousClock.now
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
        #expect(ContinuousClock.now - started < .seconds(1))
    }
}
