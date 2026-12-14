import Foundation

/// Something that sends the core's methods and waits for their answers: a core, or the
/// supervisor that keeps one running.
public protocol CoreCalling: Sendable {
    func call<Method: CoreMethod>(
        _ method: Method.Type, _ params: Method.Params?, timeout: Duration
    ) async throws -> Method.Result
}

extension CoreProcess: CoreCalling {}
extension CoreSupervisor: CoreCalling {}

// MARK: - Typed calls

extension CoreCalling {
    /// Tells the core whether a window shows boards. While none does, the core reads none;
    /// `forward` says the window came forward, which reads each board not read in the
    /// last 20 seconds. Answers what the core now holds.
    @discardableResult
    public func readerVisible(_ visible: Bool, forward: Bool = false, timeout: Duration = .seconds(5)) async throws -> Bool {
        let params = ReaderVisible.Params(visible: visible, forward: forward ? true : nil)
        return try await call(ReaderVisible.self, params, timeout: timeout).visible
    }

    /// A board's view and its revision, or only the revision, with `unchanged`, when
    /// `revision` is the one the app holds.
    public func boardView(_ board: String, holding revision: String? = nil, timeout: Duration = .seconds(5)) async throws
        -> BoardView.Result
    {
        try await call(BoardView.self, BoardView.Params(board: board, revision: revision), timeout: timeout)
    }

    /// Asks the core to read a board now, and answers what it did.
    public func refreshBoard(_ board: String, timeout: Duration = .seconds(5)) async throws -> BoardRefresh.Outcome {
        try await call(BoardRefresh.self, BoardRefresh.Params(board: board), timeout: timeout).outcome
    }

    /// The state of every board the core holds, without keys.
    public func boardsStatus(timeout: Duration = .seconds(5)) async throws -> [BoardState] {
        try await call(BoardsStatus.self, nil, timeout: timeout).boards
    }
}

// MARK: - The poll

/// While a window shows boards, asks the core for each board's view every 2 seconds, and
/// publishes a board's view when its revision changes.
///
/// Each round says first that the window is open, so that a core started again after a
/// crash learns it, then asks which boards the core holds, and each one's view with the
/// revision the poller holds: the core answers `unchanged` when that is still the
/// board's, and the poller publishes nothing for it. A round that fails, while the core
/// starts again for instance, publishes nothing, and the next one asks again.
///
/// Every `reader.visible` goes out one at a time, each once the one before it was
/// answered, in the order the window's events came: the core never ends up reading for a
/// window that closed, or not reading for one that is open.
///
/// The core is never asked to do anything else: the poll reads what the core holds,
/// and only the core reads the board.
public actor BoardViewPoller {
    public enum Change: Sendable, Equatable {
        /// A board's view, new or changed, with its revision.
        case view(BoardView.Snapshot, revision: String)
        /// The core holds the board no more: it was unpaired.
        case removed(board: String)
    }

    /// Every change, in order. One reader: the app's model.
    public nonisolated let changes: AsyncStream<Change>
    /// The boards the core holds, as each round's `boards.status` names them: every round
    /// publishes them, and a reader that falls behind gets the newest only. One reader: the
    /// app's model, which tells a board it lists that nothing reads from one still to be read.
    public nonisolated let holdings: AsyncStream<[String]>

    private let publish: AsyncStream<Change>.Continuation
    private let publishHoldings: AsyncStream<[String]>.Continuation
    private let core: any CoreCalling
    private let interval: Duration
    /// The revision of each board's last published view, kept while no window is open, so
    /// a board unpaired meanwhile is reported removed when one opens again.
    private var revisions: [String: String] = [:]
    /// The boards whose view the first rounds since a window opened publish again.
    private var republish: Set<String> = []
    private var polling: Task<Void, Never>?
    /// The last `reader.visible` sent, which the next one waits for.
    private var visibleSent: Task<Bool, Never>?

    public init(core: any CoreCalling, interval: Duration = .seconds(2)) {
        self.core = core
        self.interval = interval
        let (changes, publish) = AsyncStream.makeStream(of: Change.self)
        self.changes = changes
        self.publish = publish
        let (holdings, publishHoldings) = AsyncStream.makeStream(of: [String].self, bufferingPolicy: .bufferingNewest(1))
        self.holdings = holdings
        self.publishHoldings = publishHoldings
    }

    deinit {
        publish.finish()
        publishHoldings.finish()
    }

    /// A window that shows boards opened: the poll runs until ``windowClosed()``. Its first
    /// round publishes every board's view again, and reports removed the boards unpaired
    /// while no window was open.
    public func windowOpened() {
        guard polling == nil else { return }
        republish = Set(revisions.keys)
        polling = Task { await self.run() }
    }

    /// The window came forward: the core reads each board it has not read in the last 20 seconds.
    public func windowCameForward() async {
        guard polling != nil else { return }
        _ = await sendVisible(true, forward: true).value
    }

    /// ⌘R or Retry: the core reads the board now, unless it did within 20 seconds.
    public func refresh(_ board: String) async throws -> BoardRefresh.Outcome {
        try await core.refreshBoard(board)
    }

    /// The window closed: the poll stops, its last round done, and the core stops reading.
    public func windowClosed() async {
        guard let polling else { return }
        self.polling = nil
        polling.cancel()
        // In line before the poll's round can send anything more: it sends nothing once cancelled.
        let closed = sendVisible(false)
        await polling.value
        _ = await closed.value
    }

    /// Sends `reader.visible` once the one sent before it was answered, and answers whether
    /// the core took it.
    private func sendVisible(_ visible: Bool, forward: Bool = false) -> Task<Bool, Never> {
        let previous = visibleSent
        let core = self.core
        let sent = Task<Bool, Never> {
            _ = await previous?.value
            do {
                try await core.readerVisible(visible, forward: forward)
                return true
            } catch {
                return false
            }
        }
        visibleSent = sent
        return sent
    }

    private func run() async {
        while !Task.isCancelled {
            await round()
            try? await Task.sleep(for: interval)
        }
    }

    private func round() async {
        // Checked with nothing in between: once the window closed, no true follows its false.
        guard !Task.isCancelled else { return }
        guard await sendVisible(true).value, !Task.isCancelled else { return }
        do {
            let boards = try await core.boardsStatus().map(\.board)
            publishHoldings.yield(boards)
            for board in boards {
                guard !Task.isCancelled else { return }
                let again = republish.contains(board)
                let answer = try await core.boardView(board, holding: again ? nil : revisions[board])
                guard let view = answer.view, again || answer.revision != revisions[board] else { continue }
                revisions[board] = answer.revision
                republish.remove(board)
                publish.yield(.view(view, revision: answer.revision))
            }
            for board in revisions.keys.sorted() where !boards.contains(board) {
                revisions[board] = nil
                republish.remove(board)
                publish.yield(.removed(board: board))
            }
        } catch {
            // The next round asks again.
        }
    }
}
