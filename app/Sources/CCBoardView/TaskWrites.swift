import Foundation

// A task's writes before the gate, and asking for access (CC-38), as core/PROTOCOL.md
// describes them under "Writes": the typed fields of each action, a draft of the four
// answers, and a refusal's words field by field. And what a task's page in Triage or Todo
// adds for the scoping form. The data only: what a person may send is decided in
// CCStudioModel, and only the confirmation sheet sends it.

extension BoardWrite {
    /// A task's mode, as the board spells it.
    public enum TaskMode: String, Codable, Sendable, CaseIterable, Hashable {
        /// Ordinary work.
        case standard
        /// A spike: a spike/ branch, the database schema shut, a 7-day time box.
        case spike
    }

    /// A zone a task declares, and how.
    public struct Zone: Codable, Sendable, Hashable {
        public var id: String
        public var mode: BoardView.Mode

        public init(id: String, mode: BoardView.Mode) {
            self.id = id
            self.mode = mode
        }
    }

    /// The fields of ``Action/taskCreate``: the title, and who asks when the app knows it.
    public struct TaskCreate: Codable, Sendable, Hashable {
        public var title: String
        /// The address of whoever paired the Mac, when the app knows it: the board records
        /// "unknown" without it.
        public var requestedBy: String?

        public init(title: String, requestedBy: String? = nil) {
            self.title = title
            self.requestedBy = requestedBy
        }

        enum CodingKeys: String, CodingKey {
            case title
            case requestedBy = "requested_by"
        }
    }

    /// The fields of ``Action/taskFile``: the plan, its item, and a title or the item's text.
    public struct TaskFile: Codable, Sendable, Hashable {
        public var plan: String
        public var item: String
        /// Nil: the board names the task after the item.
        public var title: String?

        public init(plan: String, item: String, title: String? = nil) {
            self.plan = plan
            self.item = item
            self.title = title
        }
    }

    /// The fields of ``Action/taskScope``: the task, and only the fields a person changed.
    public struct TaskScope: Codable, Sendable, Hashable {
        public var task: String
        /// CC-74: the task's title, one line.
        public var title: String?
        public var goal: String?
        /// Empty clears them.
        public var nonGoals: String?
        public var acceptanceCriteria: [String]?
        public var affectedZones: [Zone]?
        public var qualityGate: String?
        public var mode: TaskMode?
        public var topics: [String]?
        public var priority: BoardView.Priority?
        /// CC-74: the files the task expects to touch, from the repository's root, a folder ending
        /// in `/`, as the board keeps them. Empty clears them.
        public var expectedFiles: [String]?

        public init(
            task: String, title: String? = nil, goal: String? = nil, nonGoals: String? = nil, acceptanceCriteria: [String]? = nil,
            affectedZones: [Zone]? = nil, qualityGate: String? = nil, mode: TaskMode? = nil, topics: [String]? = nil,
            priority: BoardView.Priority? = nil, expectedFiles: [String]? = nil
        ) {
            self.task = task
            self.title = title
            self.goal = goal
            self.nonGoals = nonGoals
            self.acceptanceCriteria = acceptanceCriteria
            self.affectedZones = affectedZones
            self.qualityGate = qualityGate
            self.mode = mode
            self.topics = topics
            self.priority = priority
            self.expectedFiles = expectedFiles
        }

        enum CodingKeys: String, CodingKey {
            case task, title, goal, mode, topics, priority
            case nonGoals = "non_goals"
            case acceptanceCriteria = "acceptance_criteria"
            case affectedZones = "affected_zones"
            case qualityGate = "quality_gate"
            case expectedFiles = "expected_files"
        }
    }

    /// The fields of ``Action/taskTodo``: the task.
    public struct TaskTodo: Codable, Sendable, Hashable {
        public var task: String

        public init(task: String) {
            self.task = task
        }
    }

    /// The fields of ``Action/taskInterview``: one line to draft from.
    public struct TaskInterview: Codable, Sendable, Hashable {
        public var request: String

        public init(request: String) {
            self.request = request
        }
    }

    /// The fields of ``Action/accessRequest``: the task, the zone and how, why, and what
    /// happens without it.
    public struct AccessRequest: Codable, Sendable, Hashable {
        public var task: String
        public var zone: String
        public var mode: BoardView.Mode
        public var reason: String
        public var alternative: String

        public init(task: String, zone: String, mode: BoardView.Mode, reason: String, alternative: String) {
            self.task = task
            self.zone = zone
            self.mode = mode
            self.reason = reason
            self.alternative = alternative
        }
    }

    /// One of the board's words in a refusal, and the field it is about.
    public struct Failure: Codable, Sendable, Hashable {
        public var field: String
        public var message: String

        public init(field: String, message: String) {
            self.field = field
            self.message = message
        }
    }

    /// A draft of the four answers and their properties: the interview's, or the board's
    /// auto-triage's on a task's page. A suggestion: nothing of it is applied unless a
    /// person chooses it.
    public struct Draft: Codable, Sendable, Hashable {
        /// A zone the draft suggests, and why.
        public struct Zone: Codable, Sendable, Hashable {
            public var id: String
            public var mode: BoardView.Mode
            public var why: String?

            public init(id: String, mode: BoardView.Mode, why: String? = nil) {
                self.id = id
                self.mode = mode
                self.why = why
            }
        }

        /// The drafter's sentence when it would not draft.
        public var refusal: String?
        public var goal: String?
        public var nonGoals: String?
        public var acceptanceCriteria: [String]
        public var affectedZones: [Zone]
        public var qualityGate: String?
        public var topics: [String]
        public var priority: BoardView.Priority?
        /// What the drafter could not answer.
        public var unknowns: [String]
        /// The board's own line to show with the draft.
        public var notice: String?

        public init(
            refusal: String? = nil, goal: String? = nil, nonGoals: String? = nil, acceptanceCriteria: [String] = [],
            affectedZones: [Zone] = [], qualityGate: String? = nil, topics: [String] = [], priority: BoardView.Priority? = nil,
            unknowns: [String] = [], notice: String? = nil
        ) {
            self.refusal = refusal
            self.goal = goal
            self.nonGoals = nonGoals
            self.acceptanceCriteria = acceptanceCriteria
            self.affectedZones = affectedZones
            self.qualityGate = qualityGate
            self.topics = topics
            self.priority = priority
            self.unknowns = unknowns
            self.notice = notice
        }

        enum CodingKeys: String, CodingKey {
            case refusal, goal, topics, priority, unknowns, notice
            case nonGoals = "non_goals"
            case acceptanceCriteria = "acceptance_criteria"
            case affectedZones = "affected_zones"
            case qualityGate = "quality_gate"
        }
    }
}

extension PageView {
    /// What a task's page in Triage or Todo adds for the scoping form (CC-38): its mode, the
    /// spec fields the page could not show whole, and the board's auto-triage draft.
    public struct TaskScope: Codable, Sendable, Equatable {
        /// A spec field, as the page names one it could not show whole.
        public enum Field: String, Codable, Sendable, CaseIterable, Hashable {
            case goal
            case nonGoals = "non_goals"
            case acceptanceCriteria = "acceptance_criteria"
            case affectedZones = "affected_zones"
            case topics
            case qualityGate = "quality_gate"
        }

        public var mode: BoardWrite.TaskMode
        /// Cut, redacted or past its rows: the form leaves these as they are.
        public var cut: [Field]
        public var draft: BoardWrite.Draft?

        public init(mode: BoardWrite.TaskMode = .standard, cut: [Field] = [], draft: BoardWrite.Draft? = nil) {
            self.mode = mode
            self.cut = cut
            self.draft = draft
        }
    }
}
