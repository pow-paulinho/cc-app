import CCCoreLink
import CCStudioModel
import Foundation

// The sessions on the SSH hosts the person named, in the Studio (CC-64), as the app makes them and
// the tests make them too: Machines' Add and Remove keep the hosts in the app's defaults
// (``HostsStore``), and while the window is open the core reads each through /usr/bin/ssh, one at
// a time, and its views go to the model. Nothing here reads a file to suggest a host, nothing
// reaches a host but the core's one fixed read, and nothing starts, stops or types into a session.

/// The Studio's link to the SSH hosts' sessions: the window's events start and stop the hosts'
/// poll, its views go to the model, and Machines' Add and Remove change the hosts it asks for.
@MainActor
public final class HostsLink {
    /// The hosts' poll, while the build has a core.
    public let poller: HostsPoller?
    private let store: HostsStore
    private weak var model: StudioModel?
    private var refusal: HostRefusal?
    /// The last hand-over of the hosts to the poll, which the next waits for: they arrive in order.
    private var naming: Task<Void, Never>?

    /// A link asking `core`, the supervisor, or nothing when the build has none, every
    /// `interval` while the window is open; keeping the hosts in `store`.
    public init(core: (any CoreCalling)?, store: HostsStore, interval: Duration = .seconds(2)) {
        poller = core.map { HostsPoller(core: $0, interval: interval) }
        self.store = store
    }

    /// The hosts, as Machines shows them.
    public var hosts: [String] { store.hosts }

    /// The window's events, each to the poll, in the order they came. The close ends once the
    /// rounds under way are over, and the core gets nothing more from the poll until the window
    /// opens again.
    public var events: StudioWindowEvents {
        StudioWindowEvents(
            opened: { [weak self] in
                guard let self else { return }
                await self.namingDone()
                await self.poller?.name(hosts: self.store.hosts)
                await self.poller?.windowOpened()
            },
            cameForward: { [weak self] in await self?.poller?.windowCameForward() },
            closed: { [weak self] in
                guard let poller = self?.poller else { return }
                await poller.windowClosed()
                await poller.roundsDone()
            })
    }

    /// Hands the model the hosts and the last name refused, and every view of their sessions the
    /// poll publishes, from now on.
    public func feed(_ model: StudioModel) {
        self.model = model
        model.machinesChanged(hosts: store.hosts, refusal: refusal)
        guard let poller else { return }
        let views = poller.views
        Task { [weak model] in
            for await view in views {
                model?.receivedHosts(view)
            }
        }
    }

    /// Add or Remove: a name typed is kept once it is a host's name not named yet, and one that
    /// is not is said; the poll asks for the hosts as they are now, at once while the window is
    /// open.
    public func change(_ change: HostChange) {
        let changed = Machines(hosts: store.hosts, refusal: refusal).changed(change)
        if changed.hosts != store.hosts { store.setHosts(changed.hosts) }
        refusal = changed.refusal
        model?.machinesChanged(hosts: store.hosts, refusal: refusal)
        guard let poller else { return }
        let hosts = store.hosts
        let previous = naming
        naming = Task {
            await previous?.value
            await poller.name(hosts: hosts)
        }
    }

    /// Waits until the poll has been handed every change so far.
    public func namingDone() async {
        await naming?.value
    }
}
