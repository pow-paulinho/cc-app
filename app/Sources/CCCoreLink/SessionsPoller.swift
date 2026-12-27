import CCSessions
import Foundation

/// While the Studio's window is open, asks the core for this Mac's sessions every 2 seconds,
/// with the claude the app names, and publishes the view when its revision changes (CC-57). The
/// core answers `unchanged` while the revision it holds is the poller's, and the poller
/// publishes nothing then. A round that fails, while the core starts again say, publishes
/// nothing, and the next asks for the whole view again.
///
/// The sessions are the Mac's, not a board's: asking costs no board's budget, and the core's
/// first answer starts what it reads them from. Nothing is asked while the window is closed,
/// and the poller asks the core nothing else.
public actor SessionsPoller {
    /// Each view whose revision changed, in the order the core answered them.
    public nonisolated let views: AsyncStream<SessionsView.Snapshot>
    private let publish: AsyncStream<SessionsView.Snapshot>.Continuation
    private let core: any CoreCalling
    private let interval: Duration
    private var claude: String?
    private var revision: String?
    private var windowOpen = false
    private var polling: Task<Void, Never>?
    /// The round under way, which the next waits for.
    private var asking: Task<Void, Never>?
    /// How many rounds have ended: the tests wait on it.
    private(set) var rounds = 0

    /// A poller asking `core`, the supervisor, every `interval` while the window is open.
    public init(core: any CoreCalling, interval: Duration = .seconds(2)) {
        self.core = core
        self.interval = interval
        let (views, publish) = AsyncStream.makeStream(of: SessionsView.Snapshot.self, bufferingPolicy: .bufferingNewest(8))
        self.views = views
        self.publish = publish
    }

    deinit {
        publish.finish()
    }

    /// The claude the app names, which the core runs as `claude agents --json`: nil names none.
    /// A change is asked at once while the window is open.
    public func name(claude: String?) async {
        guard claude != self.claude else { return }
        self.claude = claude
        if windowOpen { await round() }
    }

    /// The window opened: the poll starts, with a round at once.
    public func windowOpened() {
        windowOpen = true
        guard polling == nil else { return }
        polling = Task { [weak self, interval] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.round()
                try? await Task.sleep(for: interval)
            }
        }
    }

    /// The window came forward: a round at once.
    public func windowCameForward() async {
        guard windowOpen else { return }
        await round()
    }

    /// The window closed: the poll stops. The core keeps what it reads the sessions from.
    public func windowClosed() {
        windowOpen = false
        polling?.cancel()
        polling = nil
    }

    /// One round, after the one under way: the view, or that it is unchanged.
    private func round() async {
        let previous = asking
        let task = Task {
            await previous?.value
            await ask()
        }
        asking = task
        await task.value
    }

    private func ask() async {
        defer { rounds += 1 }
        do {
            let result = try await core.sessionsView(claude: claude, holding: revision)
            revision = result.revision
            if let view = result.view { publish.yield(view) }
        } catch {
            // The core started again, or did not answer: the next round asks for the whole view.
            revision = nil
        }
    }

    /// Waits until `count` rounds have ended, or a second has passed: the tests'.
    func roundsEnded(_ count: Int) async {
        for _ in 0..<200 where rounds < count {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}
