import Foundation

// A session's terminal in the app, as core/PROTOCOL.md describes it under "A session's terminal
// in the app" (CC-61): the data only, with no core. CCCoreLink asks the core for it; the Studio's
// model checks the answer, and the terminal view, CCTerminal, runs exactly what it names.

/// The attach the terminal view runs to show the herdr-core terminal a session runs in: the
/// app's herdr-core, attached to that terminal as a viewer that types. The core names it, only
/// for a terminal a session of its sessions view runs in, and runs none of it.
public enum TerminalAttach: Sendable {
    /// The terminal, as the sessions view names it: `t7`.
    public struct Params: Codable, Sendable, Equatable {
        public var terminal: String

        public init(terminal: String) {
            self.terminal = terminal
        }
    }

    /// The attach, or why the core names none.
    public struct Result: Codable, Sendable, Equatable {
        public var terminal: String
        public var status: Status
        /// With `ok`: the app's herdr-core, by its absolute path.
        public var program: String?
        /// With `ok`: the whole argv: `program`, then `attach`, `--` and the terminal.
        public var argv: [String]?
        /// With `ok`: the folder it starts in.
        public var cwd: String?
        /// With `ok`: the whole environment, as `NAME=value`, which the core builds whole.
        public var env: [String]?
        /// With `ok`, when herdr-core gives it: the terminal's size in cells, which the view opens at.
        public var cols: Int?
        public var rows: Int?
        /// With `refused`: why.
        public var reason: Refusal?

        public init(
            terminal: String, status: Status, program: String? = nil, argv: [String]? = nil, cwd: String? = nil,
            env: [String]? = nil, cols: Int? = nil, rows: Int? = nil, reason: Refusal? = nil
        ) {
            self.terminal = terminal
            self.status = status
            self.program = program
            self.argv = argv
            self.cwd = cwd
            self.env = env
            self.cols = cols
            self.rows = rows
            self.reason = reason
        }
    }

    public enum Status: String, Codable, Sendable, CaseIterable {
        case ok, refused
    }

    /// Why the core names no attach for a terminal.
    public enum Refusal: String, Codable, Sendable, CaseIterable {
        /// No session of the sessions view runs in it: the session ended and its terminal runs
        /// on, or no sessions view has listed it.
        case notListed = "not_listed"
        /// The app's herdr-core is not running, or has not listed its terminals since it started.
        case herdrNotRunning = "herdr_not_running"
        /// herdr-core lists no live terminal of that address.
        case terminalEnded = "terminal_ended"
    }
}
