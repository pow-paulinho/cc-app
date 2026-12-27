import CCSessions
import Foundation

/// While the Studio's window is open, asks the core for the sessions on the SSH hosts the person
/// named every 2 seconds, and publishes the view when its revision changes (CC-64). The core
/// reads one host at a time, each every 10 seconds at most, so a host is read about every 10
/// seconds while the window is open; it answers `unchanged` while the revision it holds is the
/// poller's, and the poller publishes nothing then. A round that fails, while the core starts
/// again say, publishes nothing, and the next asks for the whole view again.
///
/// Nothing is asked while the window is closed, nor while no host is named, and no host is
/// asked for that the person did not name. Rounds go one at a time, in order; one that waited
/// for another while the window closed asks nothing, and once ``roundsDone()`` returns after the
/// close, the core gets nothing more from the poller until the window opens again. The poller
/// asks the core nothing else.
public actor HostsPoller {
    /// Each view whose revision changed, in the order the core answered them.
    public nonisolated let views: AsyncStream<HostsView.Snapshot>
    private let publish: AsyncStream<HostsView.Snapshot>.Continuation
    private let core: any CoreCalling
    private let interval: Duration
    private var hosts: [String] = []
    /// The hosts the core last answered for: nil before its first answer, and after a round failed.
    private var told: [String]?
    private var revision: String?
    private var windowOpen = false
    private var polling: Task<Void, Never>?
    /// The last round queued, which waits for the one before it.
    private var asking: Task<Void, Never>?

    /// A poller asking `core`, the supervisor, every `interval` while the window is open.
    public init(core: any CoreCalling, interval: Duration = .seconds(2)) {
        self.core = core
        self.interval = interval
        let (views, publish) = AsyncStream.makeStream(of: HostsView.Snapshot.self, bufferingPolicy: .bufferingNewest(8))
        self.views = views
        self.publish = publish
    }

    deinit {
        publish.finish()
    }

    /// The hosts the person named, in their order. A change queues a round at once while the
    /// window is open: one host fewer, and the core forgets it.
    public func name(hosts: [String]) {
        guard hosts != self.hosts else { return }
        self.hosts = hosts
        if windowOpen { queueRound() }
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

    /// The window came forward: a round, queued at once.
    public func windowCameForward() {
        guard windowOpen else { return }
        queueRound()
    }

    /// The window closed: the poll stops, and a round queued before asks nothing. A round whose
    /// question the core already has may still be answered: ``roundsDone()`` waits for it.
    public func windowClosed() {
        windowOpen = false
        polling?.cancel()
        polling = nil
    }

    /// Waits until every round queued so far is over.
    public func roundsDone() async {
        await asking?.value
    }

    /// One round, after the one under way, waited for.
    private func round() async {
        await queueRound().value
    }

    /// Queues one round, after the one under way: the view, or that it is unchanged.
    @discardableResult
    private func queueRound() -> Task<Void, Never> {
        let previous = asking
        let task = Task {
            await previous?.value
            await ask()
        }
        asking = task
        return task
    }

    private func ask() async {
        // A round that waited for another while the window closed asks nothing.
        guard windowOpen else { return }
        let asked = hosts
        // With no host named, the core is told once, and then asked nothing.
        guard !asked.isEmpty || (told.map { !$0.isEmpty } ?? false) else { return }
        do {
            let result = try await core.hostsView(asked, holding: revision)
            revision = result.revision
            told = asked
            if let view = result.view { publish.yield(view) }
        } catch {
            // The core started again, or did not answer: the next round asks for the whole view.
            revision = nil
            told = nil
        }
    }
}
