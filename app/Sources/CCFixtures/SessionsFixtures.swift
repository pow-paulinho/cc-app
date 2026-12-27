import CCBoardView
import CCStudioModel
import Foundation

/// This Mac's agent sessions in each state the task names (CC-57), through the app's own
/// model, at the Studio fixtures' clock: no session; workers and Leads on two boards, a Lead's
/// sessions found through herdr-core's parent terminal and through the processes' parents, and
/// one in no board's folder; herdr-core stopped; the core reading, and stopped; and the board's
/// checkout and the programs chosen, checked, refused and not found. Then the sessions on SSH
/// machines (CC-64): a host read, from each board's page; a host unreachable beside one read;
/// two hosts read; hosts refused and not read in each way, with a name refused in Machines; the
/// core reading them; and the core stopped. Then Codex's sessions beside Claude Code's (CC-65):
/// started through CC, one waiting for the person to sign in and one whose turn ended, and one
/// the app did not start, not reported, with codex found. What the catalog draws, and what the
/// tests on Linux read.
public enum SessionsFixtures {
    public static let ccApp = StudioFixtures.ccApp
    public static let commitcycle = StudioFixtures.commitcycle
    /// The person's home on the fixtures' Mac.
    public static let home = "/Users/someone"

    /// Every state, by name, in the order the catalog draws them.
    public static let named: [(name: String, state: StudioState)] = [
        ("sessions-room", room()),
        ("sessions-none", page(none, showing: ccApp)),
        ("sessions-two-boards", page(twoBoards, showing: ccApp)),
        ("sessions-other-board", page(twoBoards, showing: commitcycle)),
        ("sessions-herdr-stopped", page(herdrStopped, showing: ccApp)),
        ("sessions-reading", page(nil, showing: ccApp)),
        ("sessions-core-stopped", coreStopped()),
        ("sessions-checking", page(twoBoards, showing: ccApp, mac: checking)),
        ("sessions-refused-inside", page(twoBoards, showing: ccApp, mac: refused(insideCheckout))),
        ("sessions-refused-other-board", page(twoBoards, showing: ccApp, mac: refused(otherBoard))),
        ("sessions-not-found", page(none, showing: ccApp, mac: notFound)),
        // CC-64: the sessions on SSH machines, and Machines.
        ("sessions-machine-read", machines(page(twoBoards, showing: ccApp), [buildBoxRead])),
        ("sessions-machine-other-board", machines(page(twoBoards, showing: commitcycle), [buildBoxRead])),
        ("sessions-machine-unreachable", machines(page(twoBoards, showing: ccApp), [buildBoxRead, miniUnreachable])),
        ("sessions-machines-two", machines(page(none, showing: ccApp), [buildBoxRead, miniRead])),
        ("sessions-machine-refused", machines(page(none, showing: ccApp), refusedHosts, refusal: dashRefusal)),
        ("sessions-machine-not-read", machines(page(none, showing: ccApp), notReadHosts)),
        ("sessions-machine-reading", machines(page(twoBoards, showing: ccApp), [], named: [buildBox, mini])),
        ("sessions-machine-core-stopped", machinesCoreStopped()),
        // CC-65: Codex's sessions beside Claude Code's, and codex found.
        ("sessions-codex", page(withCodex, showing: ccApp, mac: macWithCodex)),
    ]

    /// The state of a fixture, by name.
    public static func state(named name: String) -> StudioState? {
        named.first { $0.name == name }?.state
    }

    // MARK: - The sessions

    /// A session as the core reports it, its state taken `ago` seconds before the fixtures' clock.
    public static func session(
        _ id: String, engine: SessionsView.Engine = .claude, cwd: String, branch: String? = nil, board: BoardName? = nil,
        task: String? = nil, startedBy: SessionsView.Starter = .you, lead: String? = nil, terminal: String? = nil,
        state: SessionsView.State, waitingFor: SessionsView.Wait? = nil, ago: TimeInterval, pid: Int? = nil, name: String? = nil,
        heardFrom: SessionsView.Source = .hooks
    ) -> SessionsView.Session {
        SessionsView.Session(
            id: id, engine: engine, cwd: cwd, branch: branch, board: board?.description, task: task, startedBy: startedBy, lead: lead,
            terminal: terminal, state: state, waitingFor: waitingFor, since: StudioFixtures.iso(-ago), pid: pid, name: name,
            heardFrom: heardFrom)
    }

    /// The Lead on pow/cc-app's main, and the two sessions it started: one in a terminal of the
    /// app's herdr-core whose parent is the Lead's, and one the processes' parents tie to it.
    public static let ccAppLead = session(
        "5b1d9e07-8c3a-4f2e-b6d4-2a9c7e1f0b11", cwd: "\(home)/code/cc-app", branch: "main", board: ccApp, terminal: "t3",
        state: .working, ago: 12 * 60, pid: 48002, name: "Lead for P-1")
    public static let byTerminal = session(
        "0f6c7a52-2b2b-4c52-9a52-6d1e8b3f0c52", cwd: "\(home)/code/cc-app-wt/cc-14", branch: "task/CC-14-the-studio-window", board: ccApp,
        task: "CC-14", startedBy: .lead, lead: ccAppLead.id, terminal: "t4", state: .waiting, waitingFor: .permission, ago: 2 * 60,
        pid: 48211)
    public static let byProcess = session(
        "a2e4c6d8-1f3b-4d5a-8c7e-9b0a1c2d3e4f", cwd: "\(home)/code/cc-app-wt/cc-15", branch: "task/CC-15-the-onboarding", board: ccApp,
        task: "CC-15", startedBy: .lead, lead: ccAppLead.id, state: .working, ago: 40, pid: 48390)

    /// Workers and Leads on two boards, a Lead that ended, and a session in no board's folder.
    public static let twoBoards = SessionsView.Snapshot(
        sessions: SessionsView.Sessions(rows: [
            // The newest state first, as the core lists them.
            byProcess,
            byTerminal,
            session(
                "c3d5e7f9-0a2b-4c6d-8e0f-1a3b5c7d9e1f", cwd: "\(home)/code/commitcycle-CC-1431", branch: "task/CC-1431-zone-risk",
                board: commitcycle, task: "CC-1431", terminal: "t6", state: .working, ago: 6 * 60, pid: 51020),
            session("agent:bg7", cwd: "\(home)/code/cc-app", branch: "main", board: ccApp, state: .ended, ago: 7 * 60, heardFrom: .agents),
            ccAppLead,
            session(
                "e5f7a9b1-2c4d-4e6f-8a0b-3c5d7e9f1a2b", cwd: "\(home)/code/commitcycle-CC-1428", branch: "task/CC-1428-review-page",
                board: commitcycle, task: "CC-1428", startedBy: .cc, terminal: "t7", state: .turnEnded, ago: 18 * 60, pid: 51388),
            session("pid:47710", cwd: "\(home)/notes", state: .turnEnded, ago: 58 * 60, pid: 47710, heardFrom: .agents),
            session(
                "f7a9b1c3-4d6e-4f8a-0b2c-5d7e9f1a3b5c", cwd: "\(home)/code/commitcycle", branch: "main", board: commitcycle,
                state: .turnEnded, ago: 3 * 3600, pid: 50110, name: "Triage the plan", heardFrom: .agents),
        ]),
        herdr: SessionsView.Herdr(status: .running, terminals: 4),
        hooks: SessionsView.Hooks(status: .listening, socket: "/var/folders/xy/abcdefghijklmnop0123456789/T/cc-for-mac/hook.sock"),
        agents: SessionsView.Agents(status: .polling))

    /// No session anywhere on this Mac.
    public static let none = SessionsView.Snapshot(
        sessions: SessionsView.Sessions(rows: []), herdr: SessionsView.Herdr(status: .running, terminals: 0),
        hooks: SessionsView.Hooks(status: .listening, socket: "/var/folders/xy/abcdefghijklmnop0123456789/T/cc-for-mac/hook.sock"),
        agents: SessionsView.Agents(status: .polling))

    // MARK: - Codex's sessions (CC-65)

    /// A Codex session started through CC for pow/cc-app's CC-66, waiting for the person to sign
    /// in, as herdr-core's terminal t8 reports it.
    public static let codexSigningIn = session(
        "codex:52390", engine: .codex, cwd: "\(home)/code/cc-app-CC-66", branch: "task/CC-66-the-mac-check-s-tests", board: ccApp,
        task: "CC-66", startedBy: .cc, terminal: "t8", state: .waiting, waitingFor: .auth, ago: 30, pid: 52390, heardFrom: .herdr)
    /// One started through CC for CC-65 whose turn ended, as Codex's notify told cc-hook.
    public static let codexTurnEnded = session(
        "codex:52114", engine: .codex, cwd: "\(home)/code/cc-app-CC-65", branch: "task/CC-65-codex-sessions-shown-beside-claude-code-",
        board: ccApp, task: "CC-65", startedBy: .cc, terminal: "t5", state: .turnEnded, ago: 3 * 60, pid: 52114)
    /// A codex the person started on pow/cc-app's main: nothing reports its state.
    public static let codexNotReported = session(
        "codex:50877", engine: .codex, cwd: "\(home)/code/cc-app", branch: "main", board: ccApp, state: .notReported, ago: 21 * 60,
        pid: 50877, heardFrom: .processes)

    /// Codex's sessions beside Claude Code's, on both boards.
    public static let withCodex: SessionsView.Snapshot = {
        var view = twoBoards
        var rows = view.sessions.rows
        rows.insert(codexSigningIn, at: 0)
        rows.insert(codexTurnEnded, at: 3)
        rows.insert(codexNotReported, at: 8)
        view.sessions = SessionsView.Sessions(rows: rows)
        view.herdr = SessionsView.Herdr(status: .running, terminals: 6)
        return view
    }()

    /// The same sessions with herdr-core stopped: the core says why, and counts no terminal.
    public static let herdrStopped: SessionsView.Snapshot = {
        var view = twoBoards
        view.herdr = SessionsView.Herdr(
            status: .failed, message: "herdr-core did not start (exit 1): the app's herdr-core folder is not writable.")
        return view
    }()

    // MARK: - This Mac

    /// pow/cc-app's checkout chosen, claude found in a usual place, codex in none (CC-65), and
    /// cycle chosen.
    public static let mac = MacSetup(
        checkouts: [ccApp: "\(home)/code/cc-app"],
        programs: [
            .claude: .found("\(home)/.local/bin/claude"), .codex: .notFound(searched: MacProgram.usualPlaces(home: home)),
            .cycle: .chosen("\(home)/tools/cycle"),
        ])

    /// CC-65: the same, with codex found in Homebrew's place: a start may run either.
    public static let macWithCodex: MacSetup = {
        var setup = mac
        setup.programs[.codex] = .found("/opt/homebrew/bin/codex")
        return setup
    }()

    /// A folder the person chose, which the core is checking.
    public static let checking: MacSetup = {
        var setup = mac
        setup.checking[.checkout(ccApp)] = "\(home)/code/cc-app-wt/cc-14"
        return setup
    }()

    /// The core's refusal of a folder inside the checkout, and of a checkout of another board.
    public static let insideCheckout = CheckoutCheck.Result(
        board: ccApp.description, path: "\(home)/code/cc-app/app", status: .refused, reason: .notTopLevel, top: "\(home)/code/cc-app")
    public static let otherBoard = CheckoutCheck.Result(
        board: ccApp.description, path: "\(home)/code/commitcycle", status: .refused, reason: .otherBoard, names: commitcycle.description)

    /// pow/cc-app's checkout as it was, and the core's refusal of the folder chosen since.
    public static func refused(_ answer: CheckoutCheck.Result) -> MacSetup {
        var setup = mac
        setup.refusals[.checkout(ccApp)] = .checkout(answer)
        return setup
    }

    /// No checkout chosen, claude and codex in none of the usual places, and a cycle chosen that is
    /// not one.
    public static let notFound = MacSetup(
        programs: [
            .claude: .notFound(searched: MacProgram.usualPlaces(home: home)), .codex: .notFound(searched: MacProgram.usualPlaces(home: home)),
            .cycle: .notFound(searched: MacProgram.usualPlaces(home: home)),
        ],
        refusals: [.program(.cycle): .program(.cycle, path: "\(home)/Downloads/cycle-0.1.26.tar.gz", .otherName)])

    // MARK: - States

    /// Both boards read, the sessions page of `board` open over its room.
    public static func page(_ view: SessionsView.Snapshot?, showing board: BoardName, mac: MacSetup = mac) -> StudioState {
        var state = read(view, mac: mac)
        state.select(board)
        state.open(.sessions(board))
        return state
    }

    /// pow/cc-app's room, with its sessions' row, and This Mac's line.
    static func room() -> StudioState {
        var state = read(twoBoards, mac: mac)
        state.select(ccApp)
        return state
    }

    /// The core stopped after the sessions were read: the page reads none until it runs.
    static func coreStopped() -> StudioState {
        var state = page(twoBoards, showing: ccApp)
        state.coreChanged(.stopped)
        return state
    }

    // MARK: - SSH machines (CC-64)

    /// The hosts the fixtures name: a Linux machine by its alias, and a Mac with a user before its name.
    public static let buildBox = "build-box"
    public static let mini = "someone@mini.local"

    /// A session on a host as the core reports it, started `ago` seconds before the fixtures' clock.
    public static func hostSession(
        _ pid: Int, engine: HostsView.Engine = .claude, cwd: String, branch: String? = nil, board: BoardName? = nil,
        task: String? = nil, startedBy: HostsView.Starter = .you, lead: Int? = nil, ago: TimeInterval
    ) -> HostsView.Session {
        HostsView.Session(
            pid: pid, engine: engine, cwd: cwd, branch: branch, board: board?.description, task: task, startedBy: startedBy, lead: lead,
            since: StudioFixtures.iso(-ago))
    }

    /// build-box, read 8 s ago: on pow/cc-app a Lead on main and the session it started for a
    /// task in review; a Codex session on pow/commitcycle's CC-1431; and one in no board's folder.
    public static let buildBoxRead = HostsView.Host(
        host: buildBox, status: .read, checkedAt: StudioFixtures.iso(-8), readAt: StudioFixtures.iso(-8),
        sessions: HostsView.Sessions(rows: [
            // The newest first, as the core lists them.
            hostSession(
                61207, cwd: "/home/someone/cc-app-wt/cc-5", branch: "task/CC-5-pair-this-mac", board: ccApp, task: "CC-5", startedBy: .lead,
                lead: 60110, ago: 9 * 60),
            hostSession(
                60488, engine: .codex, cwd: "/home/someone/commitcycle-CC-1431", branch: "task/CC-1431-zone-risk", board: commitcycle,
                task: "CC-1431", ago: 25 * 60),
            hostSession(60110, cwd: "/home/someone/cc-app", branch: "main", board: ccApp, ago: 41 * 60),
            hostSession(58012, cwd: "/home/someone/scratch", ago: 2 * 3600),
        ]))

    /// The Mac, read 3 s ago: a Lead on pow/cc-app's main and a task's session it started, and a
    /// session on a board this Mac is not paired with.
    public static let miniRead = HostsView.Host(
        host: mini, status: .read, checkedAt: StudioFixtures.iso(-3), readAt: StudioFixtures.iso(-3),
        sessions: HostsView.Sessions(rows: [
            hostSession(
                9311, cwd: "/Users/someone/code/cc-app-wt/cc-64", branch: "task/CC-64-sessions-on-an-ssh-machine", board: ccApp, task: "CC-64",
                startedBy: .lead, lead: 9188, ago: 4 * 60),
            hostSession(9188, cwd: "/Users/someone/code/cc-app", branch: "main", board: ccApp, ago: 30 * 60),
            hostSession(8020, engine: .codex, cwd: "/Users/someone/code/site", branch: "main", board: BoardName("acme/site"), ago: 3 * 3600),
        ]))

    /// The Mac, out of reach for 5 minutes: ssh timed out a moment ago.
    public static let miniUnreachable = HostsView.Host(
        host: mini, status: .unreachable, message: "ssh: connect to host mini.local port 22: Operation timed out",
        checkedAt: StudioFixtures.iso(-4), readAt: StudioFixtures.iso(-5 * 60))

    /// Hosts ssh would not log in to: no host key kept, every key refused, and a host key changed.
    public static let refusedHosts = [
        HostsView.Host(
            host: buildBox, status: .hostKeyUnknown,
            message: "No ED25519 host key is known for build-box and you have requested strict checking.", checkedAt: StudioFixtures.iso(-6)),
        HostsView.Host(
            host: mini, status: .keyRefused, message: "someone@mini.local: Permission denied (publickey).", checkedAt: StudioFixtures.iso(-2),
            readAt: StudioFixtures.iso(-2 * 3600)),
        HostsView.Host(
            host: "ci@runner-7", status: .hostKeyChanged,
            message: "Host key for runner-7 has changed and you have requested strict checking.", checkedAt: StudioFixtures.iso(-9)),
    ]

    /// Hosts that answered, or did not, in no way CC reads: too slow, a login shell that printed
    /// first, and a system that is neither Linux nor macOS.
    public static let notReadHosts = [
        HostsView.Host(host: buildBox, status: .tooSlow, message: "It did not answer within 15 s.", checkedAt: StudioFixtures.iso(-1)),
        HostsView.Host(
            host: "old-mac", status: .unreadable,
            message: "Its answer did not start as CC's program starts: its first line was “Welcome to old-mac”.",
            checkedAt: StudioFixtures.iso(-7), readAt: StudioFixtures.iso(-26 * 60)),
        HostsView.Host(
            host: "nas", status: .failed, message: "It is neither Linux nor macOS, the systems CC reads sessions on.",
            checkedAt: StudioFixtures.iso(-12)),
    ]

    /// A name typed that starts with a dash, as ssh's options do: not added.
    public static let dashRefusal = HostRefusal(typed: "-oProxyCommand=sh", fault: .startsWithDash)

    /// The state with the hosts named, and the core's view of `read`: by default, the hosts it read.
    public static func machines(_ state: StudioState, _ read: [HostsView.Host], named: [String]? = nil, refusal: HostRefusal? = nil) -> StudioState {
        var state = state
        state.machinesChanged(hosts: named ?? read.map(\.host), refusal: refusal)
        if !read.isEmpty { state.receiveHosts(HostsView.Snapshot(hosts: read)) }
        return state
    }

    /// The core stopped after the hosts were read: the page reads none until it runs, and Machines
    /// keeps them.
    static func machinesCoreStopped() -> StudioState {
        var state = machines(page(twoBoards, showing: ccApp), [buildBoxRead, miniUnreachable])
        state.coreChanged(.stopped)
        return state
    }

    static func read(_ view: SessionsView.Snapshot?, mac: MacSetup) -> StudioState {
        var state = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: ccApp)
        if let view { state.receiveSessions(view) }
        state.macChanged(mac)
        return state
    }
}
