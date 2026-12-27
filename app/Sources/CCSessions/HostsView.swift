import Foundation

// The Claude Code and Codex sessions on an SSH machine, as core/PROTOCOL.md describes them under
// "Sessions on an SSH machine" (CC-64): the data only, with no core. CCCoreLink asks the core for
// it (`hosts.view`); the screens that show it link no core, and draw it from here.

/// The sessions on the SSH hosts the person named, as the core last read them through
/// `/usr/bin/ssh`, with a revision that changes when the view changes and only then. CCCoreLink
/// makes this the `hosts.view` method.
public enum HostsView: Sendable {
    /// The most hosts a request names.
    public static let hostsAtMost = 10
    /// The longest name of a host the core reads, `user@` included.
    public static let nameAtMost = 255

    /// The view: each host the request named, in its order.
    public struct Snapshot: Codable, Sendable, Equatable {
        public var hosts: [Host]

        public init(hosts: [Host]) {
            self.hosts = hosts
        }

        /// The host named so, as the core read it: nil when the view does not name it.
        public func host(_ name: String) -> Host? {
            hosts.first { $0.host == name }
        }
    }

    /// One host: how its last read went, when, and its sessions as of its last read that answered.
    public struct Host: Codable, Sendable, Equatable, Identifiable {
        /// As the request named it.
        public var host: String
        public var status: Status
        /// With a failure: what went wrong, in words; ssh's own line when ssh said why.
        public var message: String?
        /// When its last read ended. ISO 8601, in UTC.
        public var checkedAt: String?
        /// When its last read that answered ended: the sessions are as of then.
        public var readAt: String?
        /// With `read`: at most 50, the newest first.
        public var sessions: Sessions?

        public init(
            host: String, status: Status, message: String? = nil, checkedAt: String? = nil, readAt: String? = nil,
            sessions: Sessions? = nil
        ) {
            self.host = host
            self.status = status
            self.message = message
            self.checkedAt = checkedAt
            self.readAt = readAt
            self.sessions = sessions
        }

        public var id: String { host }

        enum CodingKeys: String, CodingKey {
            case host, status, message, sessions
            case checkedAt = "checked_at"
            case readAt = "read_at"
        }
    }

    /// How a host's last read went: `reading` until its first ends.
    public enum Status: String, Codable, Sendable, CaseIterable {
        case reading
        case read
        /// ssh did not reach it.
        case unreachable
        /// It refused every key ssh offered.
        case keyRefused = "key_refused"
        /// The person keeps no host key for it.
        case hostKeyUnknown = "host_key_unknown"
        /// Its host key is not the one the person keeps.
        case hostKeyChanged = "host_key_changed"
        /// The read had not ended within 15 seconds.
        case tooSlow = "too_slow"
        /// It answered, but not as CC's program does.
        case unreadable
        case failed
    }

    /// At most 50 sessions, the newest first, and how many the core left out.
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

    /// One session on the host: its process, engine and folder, what its folder's checkout
    /// names, who started it, and since when it runs.
    public struct Session: Codable, Sendable, Equatable, Identifiable {
        /// Its process on the host.
        public var pid: Int
        public var engine: Engine
        /// Its folder on the host.
        public var cwd: String
        /// The branch its folder's checkout is on.
        public var branch: String?
        /// `tenant/repo`, as the checkout's `.zones/board.json` names it.
        public var board: String?
        /// The task the branch binds on that board. None: the session is a Lead.
        public var task: String?
        public var startedBy: Starter
        /// With `startedBy == .lead`: the Lead's process.
        public var lead: Int?
        /// When it started, to the second. ISO 8601, in UTC.
        public var since: String

        public init(
            pid: Int, engine: Engine = .claude, cwd: String, branch: String? = nil, board: String? = nil, task: String? = nil,
            startedBy: Starter = .you, lead: Int? = nil, since: String
        ) {
            self.pid = pid
            self.engine = engine
            self.cwd = cwd
            self.branch = branch
            self.board = board
            self.task = task
            self.startedBy = startedBy
            self.lead = lead
            self.since = since
        }

        public var id: Int { pid }

        enum CodingKeys: String, CodingKey {
            case pid, engine, cwd, branch, board, task, lead, since
            case startedBy = "started_by"
        }
    }

    /// The program the session runs: this Mac's sessions' engines, the same values and the same
    /// words, Claude Code and Codex (CC-65).
    public typealias Engine = SessionsView.Engine

    /// Who started a session on a host.
    public enum Starter: String, Codable, Sendable, CaseIterable {
        /// The person.
        case you
        /// A Lead: the nearest of its ancestors that is one of the host's sessions has no task.
        case lead
    }

    /// Whether `name` is a host's name the core reads: an alias of the person's ssh config or a
    /// host's name, with a `user@` before it or not, of letters, digits, `.`, `_` and `-`, neither
    /// part starting with a dash or a dot, 255 characters at most. The core refuses any other,
    /// and the app sends it none.
    public static func isHostName(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= nameAtMost else { return false }
        let parts = name.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return false }
        return parts.allSatisfy(isNamePart)
    }

    /// A part of a host's name: a letter, digit or `_` first, then letters, digits, `.`, `_` and `-`.
    static func isNamePart(_ part: Substring) -> Bool {
        guard let first = part.utf8.first, isLetterOrDigit(first) || first == UInt8(ascii: "_") else { return false }
        return part.utf8.allSatisfy { byte in
            isLetterOrDigit(byte) || byte == UInt8(ascii: ".") || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "-")
        }
    }

    static func isLetterOrDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }
}
