import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// The SSH hosts in the Studio (CC-64): Machines' Add keeps a name in the app's defaults, under
/// `sshHosts`, once it is a host's name the core reads, and says in words why it keeps no other;
/// while the window is open the poll asks the core for the hosts named and no other, and hands
/// the model each new view; nothing is asked while the window is closed, nor while no host is
/// named; and a round under way as the window closes sends nothing to the core after the close.
@MainActor @Suite struct HostsLinkTests {
    static let ccApp = BoardName(tenant: "pow", repo: "cc-app")!

    /// A core that answers hosts.view with each host asked for, read, and notes the hosts of each
    /// question; told to, it holds its answers until released.
    final class HostsCore: CoreCalling, @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [[String]] = []
        private var revision = 1
        private var holding = false
        private var held: [CheckedContinuation<Void, Never>] = []

        /// The hosts of each question, in the order they came.
        var questions: [[String]] { lock.withLock { asked } }

        /// From now on, each answer waits until ``release()``.
        func hold() {
            lock.withLock { holding = true }
        }

        /// The answers held go, and the next go at once.
        func release() {
            let waiting: [CheckedContinuation<Void, Never>] = lock.withLock {
                holding = false
                let waiting = held
                held = []
                return waiting
            }
            for continuation in waiting { continuation.resume() }
        }

        func call<Method: CoreMethod>(_ method: Method.Type, _ params: Method.Params?, timeout: Duration) async throws -> Method.Result {
            guard let params = params as? HostsView.Params else { throw CoreSupervisor.Failure.notReady }
            let waits: Bool = lock.withLock {
                asked.append(params.hosts)
                return holding
            }
            if waits {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    let now: Bool = lock.withLock {
                        guard holding else { return true }
                        held.append(continuation)
                        return false
                    }
                    if now { continuation.resume() }
                }
            }
            let result: HostsView.Result = lock.withLock {
                let current = "r\(revision) \(params.hosts.joined(separator: " "))"
                if params.revision == current { return HostsView.Result(revision: current, unchanged: true) }
                let read = "2026-12-27T10:00:00.000Z"
                return HostsView.Result(
                    revision: current,
                    view: HostsView.Snapshot(
                        hosts: params.hosts.map { host in
                            HostsView.Host(host: host, status: .read, checkedAt: read, readAt: read, sessions: HostsView.Sessions(rows: []))
                        }))
            }
            return try #require(result as? Method.Result)
        }
    }

    func model(_ link: HostsLink) -> StudioModel {
        let model = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
            actions: StudioActions(open: { _ in }, readAgain: { _ in }, showPairing: {}, setAppearance: { _ in }, hosts: { link.change($0) }),
            state: StudioState(paired: [Self.ccApp], core: .running(version: "0.1.0")))
        link.feed(model)
        return model
    }

    // MARK: - Add and Remove

    @Test func addKeepsAHostsNameInTheAppsDefaultsAndSaysWhyItKeepsNoOther() async throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let core = HostsCore()
        let link = HostsLink(core: core, store: HostsStore(defaults: defaults), interval: .seconds(60))
        let model = model(link)
        #expect(model.state.machines == Machines())

        model.actions.perform(.hosts(.add("build-box")))
        model.actions.perform(.hosts(.add(" -oProxyCommand=sh ")))
        #expect(model.state.machines.hosts == ["build-box"])
        #expect(model.state.machines.refusal == HostRefusal(typed: "-oProxyCommand=sh", fault: .startsWithDash))
        #expect(defaults.stringArray(forKey: AppDefaults.sshHosts) == ["build-box"])
        model.actions.perform(.hosts(.add("someone@mini.local")))
        #expect(model.state.machines.refusal == nil)
        model.actions.perform(.hosts(.add("build-box")))
        #expect(model.state.machines.refusal == HostRefusal(typed: "build-box", fault: .named))
        #expect(defaults.stringArray(forKey: AppDefaults.sshHosts) == ["build-box", "someone@mini.local"])
        // Kept: a link made again takes them from the defaults.
        #expect(HostsLink(core: nil, store: HostsStore(defaults: defaults)).hosts == ["build-box", "someone@mini.local"])

        model.actions.perform(.hosts(.remove("build-box")))
        #expect(model.state.machines.hosts == ["someone@mini.local"] && model.state.machines.refusal == nil)
        model.actions.perform(.hosts(.remove("someone@mini.local")))
        #expect(defaults.object(forKey: AppDefaults.sshHosts) == nil)
        #expect(Set((defaults.persistentDomain(forName: suite) ?? [:]).keys).isSubset(of: AppDefaults.owned))
        // The window never opened: the core was asked nothing.
        await link.namingDone()
        #expect(core.questions.isEmpty)
    }

    @Test func withoutACoreTheHostsAreKeptAndNothingIsAsked() {
        let link = HostsLink(core: nil, store: HostsStore(holding: []))
        let model = model(link)
        link.change(.add("build-box"))
        #expect(link.poller == nil && model.state.machines.hosts == ["build-box"] && model.state.machines.view == nil)
    }

    // MARK: - The poll

    @Test func whileTheWindowIsOpenThePollAsksForTheHostsNamedAndNoOtherAndHandsTheModelEachView() async throws {
        let core = HostsCore()
        let link = HostsLink(core: core, store: HostsStore(holding: []), interval: .milliseconds(20))
        let model = model(link)
        await link.events.opened()
        // A fixed wait, for nothing to happen in it: with no host named, the core is asked nothing.
        try await Task.sleep(for: .milliseconds(100))
        #expect(core.questions.isEmpty)

        link.change(.add("build-box"))
        try await until { model.state.machines.view?.hosts.map(\.host) == ["build-box"] }
        link.change(.add("someone@mini.local"))
        try await until { model.state.machines.view?.hosts.map(\.host) == ["build-box", "someone@mini.local"] }
        link.change(.remove("build-box"))
        try await until { model.state.machines.view?.hosts.map(\.host) == ["someone@mini.local"] }
        // Each question named the hosts as they were named, in their order, and no other.
        #expect(Set(core.questions).isSubset(of: [["build-box"], ["build-box", "someone@mini.local"], ["someone@mini.local"]]))

        // The last one removed: the core is told once, so that it forgets it, and asked nothing more.
        link.change(.remove("someone@mini.local"))
        try await until { core.questions.last == [] }
        let told = core.questions.count
        // A fixed wait, for nothing to happen in it.
        try await Task.sleep(for: .milliseconds(100))
        #expect(core.questions.count == told)
        await link.events.closed()
    }

    @Test func nothingIsAskedWhileTheWindowIsClosed() async throws {
        let core = HostsCore()
        let link = HostsLink(core: core, store: HostsStore(holding: ["build-box"]), interval: .milliseconds(20))
        let model = model(link)
        link.change(.add("someone@mini.local"))
        await link.namingDone()
        // A fixed wait, for nothing to happen in it: the window has not opened.
        try await Task.sleep(for: .milliseconds(100))
        #expect(core.questions.isEmpty)

        await link.events.opened()
        try await until { model.state.machines.view != nil }
        #expect(core.questions.first == ["build-box", "someone@mini.local"])
        await link.events.closed()
        let asked = core.questions.count
        // A fixed wait, for nothing to happen in it: closed, the window asks no more.
        try await Task.sleep(for: .milliseconds(100))
        #expect(core.questions.count == asked)
    }

    /// The close of CC-57's sessions poll neither waited for a round under way nor stopped one
    /// queued behind it (CC-58). The hosts' poll does not copy it: a round queued before the close
    /// asks nothing after it, and the close as the window sends it ends once the round under way
    /// is over.
    @Test func aRoundUnderWayAsTheWindowClosesSendsNothingToTheCoreAfterTheClose() async throws {
        let core = HostsCore()
        let link = HostsLink(core: core, store: HostsStore(holding: ["build-box"]), interval: .seconds(60))
        let model = model(link)
        let poller = try #require(link.poller)
        core.hold()
        await link.events.opened()
        // The first round's question reached the core, which holds its answer.
        try await until { core.questions.count == 1 }
        // Two more rounds queue behind it: the window came forward, and a host was added.
        await link.events.cameForward()
        link.change(.add("someone@mini.local"))
        await link.namingDone()
        // The window closes while the first round is under way; then the core answers it.
        await poller.windowClosed()
        core.release()
        await poller.roundsDone()
        #expect(core.questions == [["build-box"]])
        // The answer to the question asked before the close still reaches the model.
        try await until { model.state.machines.view?.hosts.map(\.host) == ["build-box"] }

        // Opened again, and closed while a round is under way: the close waits for it.
        core.hold()
        await link.events.opened()
        try await until { core.questions.count == 2 }
        let closed = Happened()
        let closing = Task { @MainActor in
            await link.events.closed()
            closed.isSet = true
        }
        // A fixed wait, in which the close must not end: the round under way holds it.
        try await Task.sleep(for: .milliseconds(100))
        #expect(!closed.isSet)
        core.release()
        await closing.value
        #expect(closed.isSet)
        #expect(core.questions == [["build-box"], ["build-box", "someone@mini.local"]])
        // A fixed wait, for nothing to happen in it: closed, the window asks no more.
        try await Task.sleep(for: .milliseconds(100))
        #expect(core.questions.count == 2)
    }
}

/// Whether something happened, on the main actor: here and in SessionsLinkTests, whether a close
/// has ended.
@MainActor
final class Happened {
    var isSet = false
}
