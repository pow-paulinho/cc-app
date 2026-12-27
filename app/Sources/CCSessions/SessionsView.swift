import Foundation

// This Mac's Claude Code sessions, as core/PROTOCOL.md describes them under "This Mac's
// sessions" (CC-52): the data only, with no core. CCCoreLink asks the core for it
// (`sessions.view`); the screens that show it link no core, and draw it from here.
//
// CC-65: and its Codex sessions beside them, each with its engine: those the app started in
// its herdr-core, with the state Codex reports there; the turn's end Codex's notify tells
// through cc-hook; and any other codex, which reports nothing but that it runs.

/// This Mac's Claude Code sessions, as the core learned them from cc-hook, from
/// `claude agents --json` and from the app's own herdr-core, with a revision that changes when
/// the view changes and only then. CCCoreLink makes this the `sessions.view` method.
public enum SessionsView: Sendable {
    /// The view: the sessions, and how each of the core's three sources stands.
    public struct Snapshot: Codable, Sendable, Equatable {
        public var sessions: Sessions
        public var herdr: Herdr
        public var hooks: Hooks
        public var agents: Agents

        public init(sessions: Sessions, herdr: Herdr, hooks: Hooks, agents: Agents) {
            self.sessions = sessions
            self.herdr = herdr
            self.hooks = hooks
            self.agents = agents
        }
    }

    /// At most 50 sessions, the newest state first, and how many the core left out.
    public struct Sessions: Codable, Sendable, Equatable {
        public var rows: [Session]
        public var leftOut: Int

        public init(rows: [Session], leftOut: Int = 0) {
            self.rows = rows
            self.leftOut = leftOut
        }

        enum CodingKeys: String, CodingKey {
            case rows
            case leftOut = "left_out"
        }
    }

    /// One session: its engine and folder, what its folder's checkout names, who started it,
    /// and its state since when.
    public struct Session: Codable, Sendable, Equatable, Identifiable {
        /// Claude Code's session id; for a session `claude agents --json` gave without one,
        /// `pid:<its process>` or `agent:<its short id>`; for Codex's, `codex:<its process>`.
        public var id: String
        public var engine: Engine
        /// The session's folder.
        public var cwd: String
        /// The branch its folder's checkout is on.
        public var branch: String?
        /// `tenant/repo`, as the checkout's `.zones/board.json` names it.
        public var board: String?
        /// The task the branch binds on that board. None on main: the session is a Lead.
        public var task: String?
        public var startedBy: Starter
        /// With `startedBy == .lead`: the Lead's session id.
        public var lead: String?
        /// The app's herdr-core terminal it runs in, as `t7`.
        public var terminal: String?
        public var state: State
        /// With `state == .waiting`, when known: what it waits for.
        public var waitingFor: Wait?
        /// When it took that state. ISO 8601, in UTC.
        public var since: String
        public var pid: Int?
        /// Its name, when Claude Code's list gives one.
        public var name: String?
        public var heardFrom: Source

        public init(
            id: String, engine: Engine = .claude, cwd: String, branch: String? = nil, board: String? = nil,
            task: String? = nil, startedBy: Starter, lead: String? = nil, terminal: String? = nil, state: State,
            waitingFor: Wait? = nil, since: String, pid: Int? = nil, name: String? = nil, heardFrom: Source
        ) {
            self.id = id
            self.engine = engine
            self.cwd = cwd
            self.branch = branch
            self.board = board
            self.task = task
            self.startedBy = startedBy
            self.lead = lead
            self.terminal = terminal
            self.state = state
            self.waitingFor = waitingFor
            self.since = since
            self.pid = pid
            self.name = name
            self.heardFrom = heardFrom
        }

        enum CodingKeys: String, CodingKey {
            case id, engine, cwd, branch, board, task, lead, terminal, state, since, pid, name
            case startedBy = "started_by"
            case waitingFor = "waiting_for"
            case heardFrom = "heard_from"
        }
    }

    /// The program the session runs.
    public enum Engine: String, Codable, Sendable, CaseIterable {
        case claude
        /// CC-65.
        case codex
    }

    /// Who started a session.
    public enum Starter: String, Codable, Sendable, CaseIterable {
        /// The person, through CC: the herdr-core terminal it runs in carries the core's label.
        case cc
        /// The person, elsewhere.
        case you
        /// A Lead: the session it was started from has no task.
        case lead
    }

    /// A session's state, from its hooks or from Claude Code's list.
    public enum State: String, Codable, Sendable, CaseIterable {
        case started
        case working
        /// Waits for the person.
        case waiting
        case turnEnded = "turn_ended"
        case ended
        /// CC-65: a Codex session nothing reports, as one the app did not start: it runs, and
        /// nothing says more.
        case notReported = "not_reported"
    }

    /// What a waiting session waits for.
    public enum Wait: String, Codable, Sendable, CaseIterable {
        case permission
        /// An answer to a question.
        case question
        case plan
        case form
        /// CC-65: Codex's, for the person to sign in.
        case auth
    }

    /// What told the core of a session: a hook, or only Claude Code's list.
    public enum Source: String, Codable, Sendable, CaseIterable {
        case hooks
        case agents
        /// CC-65: only the app's herdr-core, in whose terminal the app started a Codex session.
        case herdr
        /// CC-65: only ps, which named a codex the app did not start.
        case processes
    }

    /// The app's own herdr-core.
    public struct Herdr: Codable, Sendable, Equatable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            case starting, running, missing, failed
        }

        public var status: Status
        /// With `running`, once herdr-core has listed its terminals: how many are live, which
        /// run on when the app's window closes, and when the app quits (CC-57).
        public var terminals: Int?
        /// Why, fit to show a person.
        public var message: String?

        public init(status: Status, terminals: Int? = nil, message: String? = nil) {
            self.status = status
            self.terminals = terminals
            self.message = message
        }
    }

    /// The socket cc-hook tells the core on.
    public struct Hooks: Codable, Sendable, Equatable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            case listening, failed
        }

        public var status: Status
        /// While it listens: the socket's path, which Claude Code's hooks pass to cc-hook.
        public var socket: String?
        /// Why it does not listen, fit to show a person.
        public var message: String?

        public init(status: Status, socket: String? = nil, message: String? = nil) {
            self.status = status
            self.socket = socket
            self.message = message
        }
    }

    /// `claude agents --json`, which the core reads every 30 seconds once the app names its claude.
    public struct Agents: Codable, Sendable, Equatable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            /// The app named no claude.
            case off
            case polling
            case failed
        }

        public var status: Status
        /// Why, fit to show a person.
        public var message: String?

        public init(status: Status, message: String? = nil) {
            self.status = status
            self.message = message
        }
    }
}
