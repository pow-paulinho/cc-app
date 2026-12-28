import Foundation

// The task page complete (CC-73), as core/PROTOCOL.md describes it under "The task page
// complete": the board's overlaps for a task, the open tasks that expect or touched the same
// files. The data only: the app reads them; CCStudioModel's presenter draws them.

extension PageView {
    /// An open task that expects or touched the same files as the task, in the board's words.
    public struct OverlapTask: Codable, Sendable, Equatable, Hashable {
        /// How it meets the task's files: it expects them too, or it touched them.
        public enum How: String, Codable, Sendable, CaseIterable, Hashable {
            case expected, touched
        }

        public var taskId: String
        public var title: String
        public var state: String
        /// The task's paths it meets: the first two, and how many more.
        public var paths: Rows<String>
        public var how: How

        public init(taskId: String, title: String, state: String, paths: Rows<String> = .init(rows: []), how: How = .expected) {
            self.taskId = taskId
            self.title = title
            self.state = state
            self.paths = paths
            self.how = how
        }

        enum CodingKeys: String, CodingKey {
            case title, state, paths, how
            case taskId = "task_id"
        }
    }

    /// A task's overlaps as its page holds them: not read yet, a page of them, or why not.
    public enum Overlaps: Codable, Sendable, Equatable {
        case unread
        /// A page of them, in the board's order: `from` says where it starts.
        case read(Rows<OverlapTask>)
        case failed(String)

        enum CodingKeys: String, CodingKey {
            case state, rows, message
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            switch try container.decode(String.self, forKey: .state) {
            case "unread": self = .unread
            case "read": self = .read(try container.decode(Rows<OverlapTask>.self, forKey: .rows))
            case "failed": self = .failed(try container.decode(String.self, forKey: .message))
            case let state:
                throw DecodingError.dataCorruptedError(forKey: .state, in: container, debugDescription: "overlaps in state \(state)")
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .unread:
                try container.encode("unread", forKey: .state)
            case .read(let rows):
                try container.encode("read", forKey: .state)
                try container.encode(rows, forKey: .rows)
            case .failed(let message):
                try container.encode("failed", forKey: .state)
                try container.encode(message, forKey: .message)
            }
        }
    }
}

extension PageView {
    /// The lists a page shows a page of at a time, each by the part `page.more` names: a task's
    /// files, its related tasks and its overlaps, and a file's tasks; and how many rows a page of
    /// each holds, as core/src/protocol/messages.ts has them (`WINDOW_ROWS`).
    public enum Window: String, CaseIterable, Sendable, Hashable {
        case files, related, overlaps, tasks

        /// The rows of one page: a page of the list starts at a multiple of it.
        public var pageRows: Int {
            switch self {
            case .files: 100
            case .related, .overlaps: 5
            case .tasks: 40
            }
        }
    }
}
