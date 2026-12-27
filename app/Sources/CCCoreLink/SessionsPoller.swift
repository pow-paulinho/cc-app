import CCSessions
import Foundation

/// While the Studio's window is open, asks the core for this Mac's sessions every 2 seconds,
/// with the claude the app names, and publishes the view when its revision changes (CC-57). The
/// core answers `unchanged` while the revision it holds is the poller's, and the poller
/// publishes nothing then. A round that fails, while the core starts again say, publishes
/// nothing, and the next asks for the whole view again.
///
/// While the window is closed, it asks every 5 seconds, naming no claude, while the app wants it
/// to (CC-67): while the Island shows or a paired board's Questions notifications are on. So the
/// core runs no `claude agents --json` then: it learns a Claude Code session's state from the
/// hooks alone, and a Codex session's the app started from its terminal in herdr-core, as with
/// the window open (CC-65). Otherwise nothing is asked while the window is closed.
///
/// The sessions are the Mac's, not a board's: asking costs no board's budget, and the core's
/// first answer starts what it reads them from. The poller asks the core nothing else.
public actor SessionsPoller {
    /// How often the poll asks while the window is open: every 2 seconds.
    public static let openInterval: Duration = .seconds(2)
    /// How often it asks while the window is closed and the app wants it to (CC-67): every 5 seconds.
    public static let closedInterval: Duration = .seconds(5)

    /// Each view whose revision changed, in the order the core answered them.
    public nonisolated let views: AsyncStream<SessionsView.Snapshot>
    private let publish: AsyncStream<SessionsView.Snapshot>.Continuation
    private let core: any CoreCalling
    private let interval: Duration
    private let closedInterval: Duration
    private var claude: String?
    private var revision: String?
    private var windowOpen = false
    /// Whether the app wants the poll while the window is closed (CC-67).
    private var whileClosed = false
    /// What the poll does now: nothing, the window's, or the closed window's (CC-67).
    private var mode = Mode.off
    /// One more at each change of the mode: a round queued before a change asks nothing after
    /// it (CC-64, CC-67).
    private var epoch = 0
    private var polling: Task<Void, Never>?
    /// The round under way, which the next waits for.
    private var asking: Task<Void, Never>?

    /// What the poll does: nothing; ask every `interval` with the claude the app names, while the
    /// window is open; or ask every `closedInterval` naming none, while it is closed and the app
    /// wants it to.
    private enum Mode {
        case off, open, closed
    }

    /// A poller asking `core`, the supervisor, every `interval` while the window is open, and every
    /// `closedInterval` while it is closed and the app wants it to.
    public init(
        core: any CoreCalling, interval: Duration = SessionsPoller.openInterval,
        closedInterval: Duration = SessionsPoller.closedInterval
    ) {
        self.core = core
        self.interval = interval
        self.closedInterval = closedInterval
        let (views, publish) = AsyncStream.makeStream(of: SessionsView.Snapshot.self, bufferingPolicy: .bufferingNewest(8))
        self.views = views
        self.publish = publish
    }

    deinit {
        publish.finish()
    }

    /// The claude the app names, which the core runs as `claude agents --json`: nil names none.
    /// A change is asked at once while the window is open; while it is closed the poll names none.
    public func name(claude: String?) async {
        guard claude != self.claude else { return }
        self.claude = claude
        if mode == .open { await round() }
    }

    /// The window opened: the window's poll starts, with a round at once, in place of the closed
    /// window's, if it ran.
    public func windowOpened() {
        windowOpen = true
        follow()
    }

    /// The window came forward: a round at once.
    public func windowCameForward() async {
        guard mode == .open else { return }
        await round()
    }

    /// The window closed: the window's poll stops, and a round queued before asks nothing (CC-64).
    /// A round whose question the core already has may still be answered: ``roundsDone()`` waits
    /// for it. While the app wants it, the closed window's poll starts, with a round at once
    /// (CC-67). The core keeps what it reads the sessions from.
    public func windowClosed() {
        windowOpen = false
        follow()
    }

    /// Whether the app wants the poll while the window is closed (CC-67): every 5 seconds, naming no
    /// claude. While the window is closed, it starts at once, with a round, or stops, and a round
    /// queued before asks nothing; while it is open, it waits for the close.
    public func pollWhileClosed(_ wanted: Bool) {
        whileClosed = wanted
        follow()
    }

    /// Waits until every round queued so far is over (CC-64): after ``windowClosed()``, no round
    /// of the window's reaches the core, and after a stop no round reaches it at all.
    public func roundsDone() async {
        await asking?.value
    }

    /// The poll the window and the app's choice call for, from a change of either: the loop of the
    /// mode before stops, and the new one asks at once, then at its interval.
    private func follow() {
        let next: Mode = windowOpen ? .open : whileClosed ? .closed : .off
        guard next != mode else { return }
        mode = next
        epoch += 1
        polling?.cancel()
        polling = nil
        let every: Duration
        switch next {
        case .off: return
        case .open: every = interval
        case .closed: every = closedInterval
        }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.round()
                try? await Task.sleep(for: every)
            }
        }
    }

    /// One round, after the one under way: the view, or that it is unchanged.
    private func round() async {
        let previous = asking
        let queued = epoch
        let task = Task {
            await previous?.value
            await ask(queued)
        }
        asking = task
        await task.value
    }

    private func ask(_ epoch: Int) async {
        // A round that waited for another while the window opened or closed, or while the app
        // changed its choice, asks nothing (CC-58, CC-64, CC-67).
        guard epoch == self.epoch, mode != .off else { return }
        do {
            let result = try await core.sessionsView(claude: mode == .open ? claude : nil, holding: revision)
            revision = result.revision
            if let view = result.view { publish.yield(view) }
        } catch {
            // The core started again, or did not answer: the next round asks for the whole view.
            revision = nil
        }
    }
}
