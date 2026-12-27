import Foundation

// The audit trail, a task's whole history and the files' history (CC-33), as
// core/PROTOCOL.md describes them under "The audit trail and the files' history": the
// places the app asks the core for, and what the core read of each, bounded. The data only:
// CCCoreLink opens and reads the pages, and CCStudioModel's presenters draw them.

extension PageView {
    /// The six kinds of event the audit trail counts, in the order its totals show them.
    public enum AuditKind: String, Codable, Sendable, CaseIterable {
        case block
        case reverted
        case accessRequested = "access_requested"
        case accessApproved = "access_approved"
        case accessDenied = "access_denied"
        case close
    }

    /// How the audit trail orders its tasks.
    public enum AuditSort: String, Codable, Sendable, CaseIterable {
        /// The most notable first, then the most events: the board's default.
        case notable
        /// The most recent first.
        case recent
    }

    /// The audit trail as the app asks the core for it: what the board's GET audit takes,
    /// each left out for its default, so that one query has one form.
    public struct AuditQuery: Codable, Sendable, Hashable {
        /// The search, by task id or title; nil for none.
        public var q: String?
        /// Only the tasks with events of this kind.
        public var eventKind: AuditKind?
        /// Only the tasks with notable events: true, or nil.
        public var notable: Bool?
        /// The order: nil for the board's default, the most notable first.
        public var sort: AuditSort?
        /// The board's cursor of the page shown; nil for the first.
        public var cursor: String?

        public init(q: String? = nil, eventKind: AuditKind? = nil, notable: Bool? = nil, sort: AuditSort? = nil, cursor: String? = nil) {
            self.q = q
            self.eventKind = eventKind
            self.notable = notable
            self.sort = sort
            self.cursor = cursor
        }

        enum CodingKeys: String, CodingKey {
            case q, notable, sort, cursor
            case eventKind = "event_kind"
        }
    }

    /// The audit trail's page: the board's totals of each kind, how many tasks match (the
    /// board stops counting at 10,000), one page of them, and the cursor of the next.
    public struct AuditPage: Codable, Sendable, Equatable {
        public var totals: AuditTotals
        public var count: Int
        public var rows: Rows<AuditRow>
        public var next: String?

        public init(totals: AuditTotals, count: Int, rows: Rows<AuditRow>, next: String? = nil) {
            self.totals = totals
            self.count = count
            self.rows = rows
            self.next = next
        }
    }

    /// How many events of each kind the board recorded.
    public struct AuditTotals: Codable, Sendable, Equatable {
        public var block: Int
        public var reverted: Int
        public var accessRequested: Int
        public var accessApproved: Int
        public var accessDenied: Int
        public var close: Int

        public init(block: Int = 0, reverted: Int = 0, accessRequested: Int = 0, accessApproved: Int = 0, accessDenied: Int = 0, close: Int = 0) {
            self.block = block
            self.reverted = reverted
            self.accessRequested = accessRequested
            self.accessApproved = accessApproved
            self.accessDenied = accessDenied
            self.close = close
        }

        /// The count of one kind.
        public subscript(kind: AuditKind) -> Int {
            switch kind {
            case .block: block
            case .reverted: reverted
            case .accessRequested: accessRequested
            case .accessApproved: accessApproved
            case .accessDenied: accessDenied
            case .close: close
            }
        }

        enum CodingKeys: String, CodingKey {
            case block, reverted, close
            case accessRequested = "access_requested"
            case accessApproved = "access_approved"
            case accessDenied = "access_denied"
        }
    }

    /// A task with history: how many events, how many notable, and when the last was.
    public struct AuditRow: Codable, Sendable, Equatable {
        public var id: String
        public var title: String
        public var total: Int
        public var notable: Int
        public var lastAt: String?

        public init(id: String, title: String, total: Int, notable: Int, lastAt: String? = nil) {
            self.id = id
            self.title = title
            self.total = total
            self.notable = notable
            self.lastAt = lastAt
        }

        enum CodingKeys: String, CodingKey {
            case id, title, total, notable
            case lastAt = "last_at"
        }
    }

    /// A page of the files changed most recently, newest first, and the cursor of the next.
    public struct RecentFiles: Codable, Sendable, Equatable {
        public var rows: Rows<RecentFile>
        public var next: String?

        public init(rows: Rows<RecentFile>, next: String? = nil) {
            self.rows = rows
            self.next = next
        }
    }

    /// A file, the task that changed it last, and how many tasks changed it.
    public struct RecentFile: Codable, Sendable, Equatable {
        public var path: String
        public var taskId: String
        public var title: String
        public var state: String
        public var recordedAt: String?
        public var tasks: Int

        public init(path: String, taskId: String, title: String, state: String, recordedAt: String? = nil, tasks: Int) {
            self.path = path
            self.taskId = taskId
            self.title = title
            self.state = state
            self.recordedAt = recordedAt
            self.tasks = tasks
        }

        enum CodingKeys: String, CodingKey {
            case path, title, state, tasks
            case taskId = "task_id"
            case recordedAt = "recorded_at"
        }
    }

    /// One file's or folder's history: the tasks that changed it, newest first.
    public struct FileHistory: Codable, Sendable, Equatable {
        public var path: String
        /// The path names a folder, and the tasks are those that changed anything under it.
        public var folder: Bool
        public var tasks: Rows<FileTask>

        public init(path: String, folder: Bool, tasks: Rows<FileTask>) {
            self.path = path
            self.folder = folder
            self.tasks = tasks
        }
    }

    /// A task that changed a file: why (its goal), where it stands, and for a folder the
    /// files under it the task changed.
    public struct FileTask: Codable, Sendable, Equatable {
        /// What said the task changed it: a git diff, or the agent's report.
        public enum Source: String, Codable, Sendable, CaseIterable {
            case git, reported
        }

        public var taskId: String
        /// Nil for a task the board no longer has.
        public var title: String?
        public var state: String?
        public var goal: String?
        public var status: String
        public var source: Source
        public var recordedAt: String?
        public var files: Rows<String>

        public init(
            taskId: String, title: String? = nil, state: String? = nil, goal: String? = nil, status: String, source: Source,
            recordedAt: String? = nil, files: Rows<String> = .init(rows: [])
        ) {
            self.taskId = taskId
            self.title = title
            self.state = state
            self.goal = goal
            self.status = status
            self.source = source
            self.recordedAt = recordedAt
            self.files = files
        }

        enum CodingKeys: String, CodingKey {
            case title, state, goal, status, source, files
            case taskId = "task_id"
            case recordedAt = "recorded_at"
        }
    }

    /// One of a Done task's audit records: when its close was, who closed it, and the
    /// record whole, as the board's export prints it.
    public struct AuditRecord: Codable, Sendable, Equatable {
        public var closedAt: String?
        public var closedBy: String
        public var text: String

        public init(closedAt: String? = nil, closedBy: String, text: String) {
            self.closedAt = closedAt
            self.closedBy = closedBy
            self.text = text
        }

        enum CodingKeys: String, CodingKey {
            case text
            case closedAt = "closed_at"
            case closedBy = "closed_by"
        }
    }
}
