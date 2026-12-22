import Foundation

// What ⌘K finds (CC-24), as core/PROTOCOL.md describes it under "Find": tasks, zones and
// plans on every paired board, in what the core's board reader already holds of each. The
// data only, with no core: CCCoreLink makes this the `find` method, and CCStudioModel's
// presenter draws it.

/// Find: the core's answer to a query, from what it has already read. CCCoreLink makes this
/// the `find` method.
public enum Find: Sendable {
    /// What a match is: a task, a zone or a plan; or, in the list an empty query gives, a
    /// pending access request.
    public enum Kind: String, Codable, Sendable, CaseIterable, Hashable {
        case task, zone, plan, request
    }

    /// One match: a task with its state, a request with the id of the task that asks.
    public struct Match: Codable, Sendable, Equatable, Hashable {
        /// `tenant/repo`.
        public var board: String
        public var kind: Kind
        public var id: String
        /// A task's or plan's title, a zone's name, or the title of the task a request is
        /// of, empty when the core does not hold that task.
        public var title: String
        /// A task's state, as the board names it.
        public var state: String?
        /// A request's task.
        public var taskId: String?

        public init(board: String, kind: Kind, id: String, title: String, state: String? = nil, taskId: String? = nil) {
            self.board = board
            self.kind = kind
            self.id = id
            self.title = title
            self.state = state
            self.taskId = taskId
        }

        enum CodingKeys: String, CodingKey {
            case board, kind, id, title, state
            case taskId = "task_id"
        }
    }

    /// A board and its status, as `boards.status` gives it: in ``Answer/unread``, one the
    /// core could not search, as it has read nothing of it yet or its key stopped working; in
    /// ``Answer/stale``, one it searched in its last good read, as its reads since failed.
    public struct Board: Codable, Sendable, Equatable, Hashable {
        public var board: String
        public var status: BoardView.Status

        public init(board: String, status: BoardView.Status) {
            self.board = board
            self.status = status
        }
    }

    /// The core's answer: the matches, best first, at most 50; how many it left out; every
    /// board it holds a key for, by name; the boards it could not search; and those it searched
    /// in a read its later reads failed to replace.
    public struct Answer: Codable, Sendable, Equatable {
        public var matches: [Match]
        public var leftOut: Int
        /// `tenant/repo`, every board the core holds a key for, by name: at most 20.
        public var paired: [String]
        /// The boards the core could not search.
        public var unread: [Board]
        /// The boards whose reads fail after one worked: their matches are from that read.
        public var stale: [Board]

        public init(matches: [Match], leftOut: Int = 0, paired: [String], unread: [Board] = [], stale: [Board] = []) {
            self.matches = matches
            self.leftOut = leftOut
            self.paired = paired
            self.unread = unread
            self.stale = stale
        }

        enum CodingKeys: String, CodingKey {
            case matches, paired, unread, stale
            case leftOut = "left_out"
        }
    }

    /// The most matches one answer holds, and the longest query the core takes, in UTF-16
    /// code units, as core/src/protocol/messages.ts has them.
    public static let rows = 50
    public static let queryLength = 200
}
