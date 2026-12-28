import Foundation

// A task's writes as the person signed in at the board's service (CC-74), as core/PROTOCOL.md
// describes them under "The ask after the gate, a person's cancel, and a task's spec whole":
// the amendment of a started task's ask, whose fields are here; the cancel the board takes
// only from a person, which is a move (MoveWrites.swift); and `task.spec`, a task's spec whole,
// which the scope form and the amendment read before they show a field. The data only: what a
// person may send is decided in CCStudioModel, and only the confirmation sheet sends it.

extension BoardWrite {
    /// The fields of ``Action/taskAmend``: the task, and only the fields of its ask a person
    /// changed, at least one. Its goal, its non-goals (empty clears them), its criteria.
    public struct TaskAmend: Codable, Sendable, Hashable {
        public var task: String
        public var goal: String?
        public var nonGoals: String?
        public var acceptanceCriteria: [String]?

        public init(task: String, goal: String? = nil, nonGoals: String? = nil, acceptanceCriteria: [String]? = nil) {
            self.task = task
            self.goal = goal
            self.nonGoals = nonGoals
            self.acceptanceCriteria = acceptanceCriteria
        }

        /// Whether it changes nothing: no field of the ask is set.
        public var isEmpty: Bool {
            goal == nil && nonGoals == nil && acceptanceCriteria == nil
        }

        enum CodingKeys: String, CodingKey {
            case task, goal
            case nonGoals = "non_goals"
            case acceptanceCriteria = "acceptance_criteria"
        }
    }

    // What the core sends of a spec, and reads of one whole (its SPEC_WHOLE_TEXT and SPEC_WHOLE_ROWS),
    // each length counted as the core and the board count it, in UTF-16 code units.
    /// The most characters of a task's title: what the board keeps.
    public static let specTitleLength = 300
    /// The most characters of a goal, and of the non-goals.
    public static let specTextLength = 20_000
    /// The most criteria, and the most characters of each.
    public static let specCriteriaCount = 100
    public static let specCriterionLength = 2_000
    /// The most files a task expects to touch, as the board keeps them, and the most characters of each.
    public static let expectedFilesCount = 200
    public static let expectedFileLength = 300

    /// A line of expected files as the board keeps it (pow/commitcycle apps/api/src/overlap.ts,
    /// normalizeExpectedFiles): trimmed, without one leading `./`, nor any leading `/`. Nil when
    /// nothing is left; the board drops what starts with `..`, which ``isExpectedFile(_:)`` refuses.
    public static func keptExpectedFile(_ line: String) -> String? {
        var path = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.hasPrefix("./") { path.removeFirst(2) }
        while path.hasPrefix("/") { path.removeFirst() }
        return path.isEmpty ? nil : path
    }

    /// Whether the core sends `path` as an expected file (its EXPECTED_FILE): inside the
    /// repository, from its root, one line with no space at either end, at most 300 characters
    /// counted in UTF-16 code units.
    public static func isExpectedFile(_ path: String) -> Bool {
        guard !path.isEmpty, path.utf16.count <= expectedFileLength, !path.hasPrefix(".."), !path.hasPrefix("./"), !path.hasPrefix("/") else {
            return false
        }
        guard let first = path.unicodeScalars.first, let last = path.unicodeScalars.last,
            !CharacterSet.whitespacesAndNewlines.contains(first), !CharacterSet.whitespacesAndNewlines.contains(last)
        else { return false }
        return !path.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || $0.value == 0x7F }
    }
}

/// task.spec (CC-74): a task's spec whole, as the board holds it, for a person to change in the
/// scope form before the gate and in the amendment of its ask after it. CCCoreLink makes this
/// the `task.spec` method.
public enum TaskSpecRead: Sendable {
    public struct Params: Codable, Sendable, Equatable {
        public var board: String
        public var task: String

        public init(board: String, task: String) {
            self.board = board
            self.task = task
        }
    }

    /// A field of the spec, as the answer names one it left out.
    public enum Field: String, Codable, Sendable, CaseIterable, Hashable {
        case title, goal
        case nonGoals = "non_goals"
        case acceptanceCriteria = "acceptance_criteria"
        case affectedZones = "affected_zones"
        case qualityGate = "quality_gate"
        case topics
        case expectedFiles = "expected_files"
    }

    public struct Answer: Codable, Sendable, Equatable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            case content
            case notFound = "not_found"
            case unreachable
            case notPaired = "not_paired"
            /// The board refused the read, or answered in a shape this app cannot read.
            case refused
        }

        public var board: String
        public var task: String
        public var status: Status
        /// The task's state, as the board holds it: `In Progress`.
        public var state: String?
        public var title: String?
        public var goal: String?
        public var nonGoals: String?
        public var acceptanceCriteria: [String]?
        public var affectedZones: [BoardWrite.Zone]?
        public var qualityGate: String?
        public var mode: BoardWrite.TaskMode?
        public var topics: [String]?
        public var priority: BoardView.Priority?
        public var expectedFiles: [String]?
        /// Whether the task holds a list of zones at all (CC-87): false when the board holds none,
        /// which `affectedZones` answers as an empty list, and which the gate refuses until it
        /// declares one, even an empty one. Nil in an answer that does not say.
        public var zonesDeclared: Bool?
        /// The fields the core could not answer whole: past what it sends, holding text shaped
        /// like a key, or that the form could not give back as it is. Their values are left out.
        public var cut: [Field]?
        /// Not content: the core's words.
        public var message: String?

        public init(
            board: String, task: String, status: Status, state: String? = nil, title: String? = nil, goal: String? = nil,
            nonGoals: String? = nil, acceptanceCriteria: [String]? = nil, affectedZones: [BoardWrite.Zone]? = nil, qualityGate: String? = nil,
            mode: BoardWrite.TaskMode? = nil, topics: [String]? = nil, priority: BoardView.Priority? = nil, expectedFiles: [String]? = nil,
            zonesDeclared: Bool? = nil, cut: [Field]? = nil, message: String? = nil
        ) {
            self.board = board
            self.task = task
            self.status = status
            self.state = state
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
            self.zonesDeclared = zonesDeclared
            self.cut = cut
            self.message = message
        }

        enum CodingKeys: String, CodingKey {
            case board, task, status, state, title, goal, mode, topics, priority, cut, message
            case nonGoals = "non_goals"
            case acceptanceCriteria = "acceptance_criteria"
            case affectedZones = "affected_zones"
            case qualityGate = "quality_gate"
            case expectedFiles = "expected_files"
            case zonesDeclared = "zones_declared"
        }
    }
}
