import CCBoardView
import CCCoreLink
import CCStudioModel
import Foundation

// The guided setup's reads (CC-82), as the app makes them and the tests make them too. Once a
// connector is made for a client, the machines list is read until the board saw it call, then what
// the setup wrote until the board's map holds a zone: only while the Studio's window is open, for
// GuidedSetup.limit at most each step, and the page says why it stopped. What the setup wrote is
// read once more each time the Machines page shows its lists. Nothing here holds the connector's
// URL: the wait knows the connector by its machine id, which is not secret, and that is the model's.

/// The Studio's link to the guided setup's reads: the window's events start and stop the wait's
/// poll, and every answer goes to the model.
@MainActor
public final class SetupLink {
    /// How often each read goes, and how often the poll looks at the waits.
    public struct Intervals: Sendable {
        /// The machines list, while a wait is for a call: 10 seconds.
        public var machines: Duration
        /// What the setup wrote, while a wait is for the setup: 15 seconds.
        public var setup: Duration
        /// How often the poll looks for a read that is due.
        public var tick: Duration

        public init(machines: Duration = GuidedSetup.machinesInterval, setup: Duration = GuidedSetup.setupInterval, tick: Duration = .seconds(1)) {
            self.machines = machines
            self.setup = setup
            self.tick = tick
        }
    }

    private let core: (any CoreCalling)?
    private let intervals: Intervals
    private weak var model: StudioModel?
    private var windowOpen = false
    /// The poll, while the window is open and a wait reads; `loop` names the last one started.
    private var polling: Task<Void, Never>?
    private var loop = 0
    /// The read of what the setup wrote last asked for the Machines page.
    private var shown: SetupShown?
    /// The last read for the page, which the next waits for.
    private var reading: Task<Void, Never>?
    /// When each board's wait reads next, by the poll's clock.
    private var due: [BoardName: ContinuousClock.Instant] = [:]

    /// A link asking `core`, the supervisor, or nothing when the build has none.
    public init(core: (any CoreCalling)?, intervals: Intervals = Intervals()) {
        self.core = core
        self.intervals = intervals
    }

    /// The window's events: the poll runs while the window is open, and its close stops every
    /// wait, which the page says, once the reads under way are over.
    public var events: StudioWindowEvents {
        StudioWindowEvents(
            opened: { [weak self] in self?.windowOpened() },
            cameForward: {},
            closed: { [weak self] in await self?.windowClosed() })
    }

    /// Follows the model's state from now on: the Machines page's read, and the waits.
    public func feed(_ model: StudioModel) {
        self.model = model
        model.observe { [weak self, weak model] in
            guard let model else { return }
            self?.follow(model.state)
        }
        follow(model.state)
    }

    /// Waits until the page's reads under way are over.
    public func readsDone() async {
        while let current = reading {
            await current.value
            if reading == current { break }
        }
    }

    /// Whether the poll runs: the tests'.
    public var isPolling: Bool { polling != nil }

    private func follow(_ state: StudioState) {
        let shownNow = state.setupShown
        if shownNow != shown {
            shown = shownNow
            if let shownNow, core != nil {
                let previous = reading
                reading = Task { [weak self] in
                    await previous?.value
                    await self?.readSetup(shownNow.board, waiting: false)
                }
            }
        }
        startPolling(state)
    }

    private func windowOpened() {
        windowOpen = true
        if let model { startPolling(model.state) }
    }

    /// Every wait stops, and says so; the read under way, if one is, still hands over its answer,
    /// which moves a wait on only where it says the call came or the setup ran.
    private func windowClosed() async {
        windowOpen = false
        let poll = polling
        poll?.cancel()
        polling = nil
        due = [:]
        model?.setupWindowClosed()
        await poll?.value
        await readsDone()
    }

    private func startPolling(_ state: StudioState) {
        guard windowOpen, polling == nil, core != nil, state.setupWaiting else { return }
        loop += 1
        let id = loop
        let tick = intervals.tick
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, await self.round() else { break }
                try? await Task.sleep(for: tick)
            }
            if let self, self.loop == id { self.polling = nil }
        }
    }

    /// One look at the waits, with the model's clock: each read that is due goes, one after
    /// another. False once the window closed or no wait reads.
    private func round() async -> Bool {
        guard windowOpen, !Task.isCancelled, let model else { return false }
        let waits = model.setupReads()
        // A wait that stopped forgets when it read: once it waits again, it begins again.
        let boards = Set(waits.map(\.board))
        due = due.filter { boards.contains($0.key) }
        guard !waits.isEmpty else { return false }
        for wait in waits {
            let now = ContinuousClock.now
            let interval = wait.read == .machines ? intervals.machines : intervals.setup
            // A wait that began, or began again, reads first after one interval: the board has
            // nothing to say of a connector made a moment ago.
            guard let at = due[wait.board] else {
                due[wait.board] = now + interval
                continue
            }
            guard at <= now else { continue }
            switch wait.read {
            case .machines: await readMachines(wait.board)
            case .setup: await readSetup(wait.board, waiting: true)
            }
            guard windowOpen, !Task.isCancelled else { return false }
            due[wait.board] = ContinuousClock.now + interval
        }
        return true
    }

    private func readMachines(_ board: BoardName) async {
        guard let core else { return }
        let answer: AdminRead.Answer
        do {
            answer = try await core.readAdmin(board.description, list: .machines)
        } catch {
            answer = AdminRead.Answer(
                board: board.description, list: .machines, status: .failed, message: "\(CoreTrouble.describe(error)) Nothing was read.")
        }
        model?.waited(answer)
    }

    private func readSetup(_ board: BoardName, waiting: Bool) async {
        guard let core else { return }
        let answer: SetupRead.Answer
        do {
            answer = try await core.readSetup(board.description)
        } catch {
            answer = SetupRead.Answer(board: board.description, status: .unreachable, message: "\(CoreTrouble.describe(error)) Nothing was read.")
        }
        model?.receivedSetup(answer, waiting: waiting)
    }
}
