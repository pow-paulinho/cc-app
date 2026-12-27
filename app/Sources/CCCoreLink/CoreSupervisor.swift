import Foundation

/// Keeps the app's core running.
///
/// The first request every core gets, the first and each restarted one, is boards.set,
/// with every paired board and its key: no other request reaches a core that does not
/// hold its boards. hello follows, and checks that the core speaks this app's protocol
/// before the app relies on any other answer. Only then is the core ready; a request
/// made meanwhile waits for it, within the time it states.
///
/// A core that exits while the app runs is started again, at most three times in any
/// minute. Past that the supervisor stops trying, and its state says why, for the app
/// to show. A core that refuses this app's protocol, or the boards it was handed, is not
/// started again either: another start would end the same way.
public actor CoreSupervisor {
    public enum State: Sendable, Equatable {
        case notStarted
        /// Starting a core: the first when `restart` is 0, else the restart it is in the last minute.
        case starting(restart: Int)
        /// The core holds the boards and speaks this app's protocol.
        case ready(HelloResult)
        /// No core runs, and none starts until ``start()``. The reason, fit to show a person.
        case failed(String)
        /// The app stopped the core, for good.
        case stopped
    }

    public enum Failure: Error, Equatable, Sendable {
        case notStarted
        /// The supervisor gave up on the core, for this reason.
        case failed(String)
        /// The app stopped the core.
        case stopped
        /// No core was ready within the time the request stated.
        case notReady
    }

    public struct Policy: Sendable {
        /// How many times a core that exits is started again within `window`.
        public var maxRestarts: Int
        public var window: Duration
        /// The time boards.set and hello may each take at a start. A first launch can be
        /// slow while macOS checks the core's signature.
        public var startTimeout: Duration

        public init(maxRestarts: Int = 3, window: Duration = .seconds(60), startTimeout: Duration = .seconds(15)) {
            self.maxRestarts = maxRestarts
            self.window = window
            self.startTimeout = startTimeout
        }
    }

    /// Every change of state, in order. One reader: the app's model.
    public nonisolated let states: AsyncStream<State>
    public private(set) var state: State = .notStarted
    /// The end of each hand-over of the boards, a core's start or ``boardsChanged(timeout:)``:
    /// the boards the core then holds, as its boards.set answered, or nil when it answered
    /// nothing or the boards could not be listed. One reader: the Studio, which tells a
    /// board still being handed over from one the core left out. A reader that falls
    /// behind gets the newest only.
    public nonisolated let handOvers: AsyncStream<[String]?>

    private let policy: Policy
    private let boards: @Sendable () async throws -> [BoardCredential]
    /// The person's sessions the app holds (CC-37), handed over after hello as keys are before it.
    private let sessions: @Sendable () async throws -> [SessionCredential]
    private let now: @Sendable () -> ContinuousClock.Instant
    private let makeCore: @Sendable () -> CoreProcess
    private let publish: AsyncStream<State>.Continuation
    private let publishHandOver: AsyncStream<[String]?>.Continuation
    private nonisolated let shutdown = Shutdown()

    private var core: CoreProcess?
    /// When each restart in the current window happened.
    private var restarts: [ContinuousClock.Instant] = []
    private var waiting: [Int: CheckedContinuation<CoreProcess, any Error>] = [:]
    private var lastWaiter = 0

    /// A supervisor for the core at `executable`, which starts with the app's environment
    /// filtered by ``CoreEnvironment``. `boards` gives every paired board, with its key,
    /// each time a core starts: the keys stay where they live until then. It throws when it
    /// cannot list them: a core that starts then holds none, and ``boardsChanged(timeout:)``
    /// hands over nothing. `sessions` gives the person's sessions the app holds (CC-37), each
    /// time a core starts, handed over in session.set once hello is answered; one that cannot
    /// be listed, or that the core refuses, leaves the core holding none, and it starts all
    /// the same.
    public init(
        executable: URL, policy: Policy = Policy(),
        boards: @escaping @Sendable () async throws -> [BoardCredential],
        sessions: @escaping @Sendable () async throws -> [SessionCredential] = { [] }
    ) {
        self.init(policy: policy, boards: boards, sessions: sessions, now: { ContinuousClock.now }) {
            CoreProcess(executable: executable)
        }
    }

    /// Tests choose the core to start and the clock that counts restarts.
    init(
        policy: Policy, boards: @escaping @Sendable () async throws -> [BoardCredential],
        sessions: @escaping @Sendable () async throws -> [SessionCredential] = { [] },
        now: @escaping @Sendable () -> ContinuousClock.Instant,
        makeCore: @escaping @Sendable () -> CoreProcess
    ) {
        self.policy = policy
        self.boards = boards
        self.sessions = sessions
        self.now = now
        self.makeCore = makeCore
        let (states, publish) = AsyncStream.makeStream(of: State.self)
        self.states = states
        self.publish = publish
        let (handOvers, publishHandOver) = AsyncStream.makeStream(of: [String]?.self, bufferingPolicy: .bufferingNewest(1))
        self.handOvers = handOvers
        self.publishHandOver = publishHandOver
    }

    /// Starts a core, or starts again after the supervisor gave up. Does nothing while
    /// a core runs or starts, or once the app has stopped it.
    public func start() {
        switch state {
        case .notStarted, .failed: break
        case .starting, .ready, .stopped: return
        }
        restarts.removeAll()
        set(.starting(restart: 0))
        Task { await launch(restart: 0) }
    }

    /// Sends one request to the core once it is ready, and waits for its answer. A request
    /// made while a core starts waits for it, within `timeout`, which also bounds the
    /// answer, and is held between 100 ms and 60 s as every request's is. A request in
    /// flight when the core exits fails with ``CoreProcess/Failure/ended(status:)``: the
    /// app asks again, of the next core.
    public func call<Method: CoreMethod>(
        _ method: Method.Type, _ params: Method.Params?, timeout: Duration = .seconds(10)
    ) async throws -> Method.Result {
        let timeout = min(max(timeout, .milliseconds(100)), .seconds(60))
        let deadline = ContinuousClock.now + timeout
        let core = try await readyCore(within: timeout)
        let left = deadline - ContinuousClock.now
        return try await core.call(method, params, timeout: max(left, .milliseconds(100)))
    }

    /// Hands the core the boards again, after one is paired or removed. When they cannot be
    /// listed, throws that error and sends nothing: the core keeps the boards it holds.
    public func boardsChanged(timeout: Duration = .seconds(10)) async throws -> [BoardState] {
        do {
            let list = try await boards()
            let held = try await call(BoardsSet.self, BoardsSet.Params(boards: list), timeout: timeout).boards
            publishHandOver.yield(held.map(\.board))
            return held
        } catch {
            publishHandOver.yield(nil)
            throw error
        }
    }

    /// Hands the core the person's sessions again (CC-37), after a sign-in or a sign-out. When
    /// they cannot be listed, throws that error and sends nothing.
    @discardableResult
    public func sessionsChanged(timeout: Duration = .seconds(10)) async throws -> [String] {
        let list = try await sessions()
        return try await call(SessionSet.self, SessionSet.Params(sessions: list), timeout: timeout).sessions.map(\.base)
    }

    /// Stops the core for good, for the app's last moments: closes its input and blocks up
    /// to `timeout` while it exits, then ends it. No core starts after this. Returns false
    /// if it had to end the core itself.
    @discardableResult
    public nonisolated func stopAndWait(timeout: Duration) -> Bool {
        guard let core = shutdown.stop() else { return true }
        return core.stopAndWait(timeout: timeout)
    }

    // MARK: - Starting a core

    private func launch(restart: Int) async {
        set(.starting(restart: restart))
        let core = makeCore()
        do {
            try core.start()
        } catch {
            giveUp("The core did not start: \(error).")
            return
        }
        // Kept only once it runs. If the app stopped meanwhile, it does not run on.
        guard shutdown.keep(core) else {
            core.forceStop()
            set(.stopped)
            return
        }
        self.core = core
        await handshake(core)
        // Its exit is heard only once its start is decided. A core that refuses this app
        // and exits at once is then given up on, for its refusal, and not started again.
        // One that exits mid-start fails the request in flight, which decides it too.
        Task { [weak self] in
            let status = await core.exited()
            await self?.coreExited(core, status: status)
        }
    }

    /// boards.set, then hello, and what their answers decide: ready, given up, or ended
    /// for its exit to start the next.
    private func handshake(_ core: CoreProcess) async {
        // boards.set first; its answer is read only once hello has shown the core speaks
        // this app's protocol, so a core from another build fails for that reason. Boards
        // that cannot be listed are none: the core must hold boards before anything else,
        // and `boards` says why it has none.
        let list = (try? await boards()) ?? []
        let held: Result<BoardsSet.Result, any Error>
        do {
            held = .success(
                try await core.call(BoardsSet.self, BoardsSet.Params(boards: list), timeout: policy.startTimeout))
        } catch {
            held = .failure(error)
        }
        let hello: HelloResult
        do {
            hello = try await core.call(Hello.self, Hello.Params(), timeout: policy.startTimeout)
        } catch CoreProcess.Failure.refused(let refusal) {
            return end(core, giving: "The core refused this app: \(refusal.message)")
        } catch {
            return startFailed(core)
        }
        guard hello.protocol == appProtocolVersion else {
            return end(
                core,
                giving: "The core speaks protocol \(hello.protocol) and this app \(appProtocolVersion): they come from different builds.")
        }
        if case .failure(let error) = held {
            if case .refused(let refusal)? = error as? CoreProcess.Failure {
                return end(core, giving: "The core refused the boards: \(refusal.message)")
            }
            return startFailed(core)
        }
        // The person's sessions (CC-37), before anything else may ask for a write that takes one.
        // A start does not fail for them: without, the core holds none, and says so when asked.
        if let people = try? await sessions(), !people.isEmpty {
            _ = try? await core.call(SessionSet.self, SessionSet.Params(sessions: people), timeout: policy.startTimeout)
        }
        // One that answered and then exited is not ready: its exit starts the next.
        guard self.core === core, !shutdown.isStopping, core.terminationStatus == nil else { return }
        if case .success(let answer) = held { publishHandOver.yield(answer.boards.map(\.board)) }
        set(.ready(hello))
        let waiters = waiting.values
        waiting.removeAll()
        for waiter in waiters {
            waiter.resume(returning: core)
        }
    }

    /// The core did not finish its start: it exited, said something foreign, or did not
    /// answer in time. The first two have ended it already; one that hangs is ended here.
    /// Its exit decides what comes next.
    private func startFailed(_ core: CoreProcess) {
        guard self.core === core else { return }
        core.forceStop()
    }

    /// Gives up for a reason another start would not change, and ends the core.
    private func end(_ core: CoreProcess, giving reason: String) {
        guard self.core === core else { return }
        giveUp(reason)
        core.stop()
        Task {
            if !(await core.waitForExit(timeout: .seconds(1))) {
                core.forceStop()
            }
        }
    }

    private func coreExited(_ core: CoreProcess, status: Int32) async {
        guard self.core === core else { return }
        self.core = nil
        shutdown.forget(core)
        if shutdown.isStopping {
            set(.stopped)
            failWaiters(with: .stopped)
            return
        }
        // A core the supervisor gave up on was ended on purpose.
        if case .failed = state { return }

        let lastWords = await core.standardErrorAtExit()
            .split(whereSeparator: \.isNewline).last.map { ": \($0)" } ?? ""
        let now = self.now()
        restarts.removeAll { now - $0 >= policy.window }
        guard restarts.count < policy.maxRestarts else {
            giveUp(
                "The core stopped (status \(status))\(lastWords). It was started again \(policy.maxRestarts) times in a minute, and CC for Mac stopped trying.")
            return
        }
        restarts.append(now)
        await launch(restart: restarts.count)
    }

    // MARK: - Waiting for a core

    private func readyCore(within timeout: Duration) async throws -> CoreProcess {
        switch state {
        case .notStarted: throw Failure.notStarted
        case .failed(let reason): throw Failure.failed(reason)
        case .stopped: throw Failure.stopped
        case .ready:
            // A core that has just exited is still the ready one until its exit is heard:
            // the request waits for the next.
            if let core, core.terminationStatus == nil { return core }
        case .starting:
            break
        }
        lastWaiter += 1
        let id = lastWaiter
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                await self?.expire(id)
            }
        }
    }

    private func expire(_ id: Int) {
        waiting.removeValue(forKey: id)?.resume(throwing: Failure.notReady)
    }

    private func failWaiters(with failure: Failure) {
        let waiters = waiting.values
        waiting.removeAll()
        for waiter in waiters {
            waiter.resume(throwing: failure)
        }
    }

    private func giveUp(_ reason: String) {
        set(.failed(reason))
        failWaiters(with: .failed(reason))
    }

    private func set(_ new: State) {
        guard new != state else { return }
        state = new
        publish.yield(new)
    }
}

/// The core the app stops at exit, from a thread that cannot wait for the actor: kept
/// under a lock, with whether the app has stopped.
private final class Shutdown: @unchecked Sendable {
    private let lock = NSLock()
    private var core: CoreProcess?
    private var stopping = false

    var isStopping: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopping
    }

    /// Keeps the core that runs now. False once the app has stopped: nothing is kept.
    func keep(_ core: CoreProcess) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !stopping else { return false }
        self.core = core
        return true
    }

    func forget(_ core: CoreProcess) {
        lock.lock()
        defer { lock.unlock() }
        if self.core === core { self.core = nil }
    }

    /// Marks the app stopping, and hands over the core to stop.
    func stop() -> CoreProcess? {
        lock.lock()
        defer { lock.unlock() }
        stopping = true
        let core = self.core
        self.core = nil
        return core
    }
}
