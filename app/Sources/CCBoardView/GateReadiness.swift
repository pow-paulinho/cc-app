import Foundation

// How near a task is to the gate (CC-85), as core/PROTOCOL.md describes it under "How near a
// task is to the gate": the board's own rules, which the core holds a copy of, said of a task's
// spec. The data only, with no core: CCCoreLink makes this the `gate.readiness` method, a task's
// page carries one, and CCStudioModel draws them.

/// How near a task is to the gate, by the board's own rules. CCCoreLink makes this the
/// `gate.readiness` method, which answers it for the answers a person is typing.
public enum GateReadiness: Sendable {
    /// What the board's rules say of a task: its spec counted as the console counts it, n of 5;
    /// each answer the spec lacks, in the gate's words; once the spec is complete, each zone the
    /// gate would refuse it for, or what the core has not read to tell; and whether nothing the
    /// rules ask is missing. The board decides: `ready` says only what its rules say.
    public struct Readiness: Codable, Sendable, Equatable, Hashable {
        /// The spec counted as the console counts it, out of ``Readiness/total``.
        public var score: Int
        /// The answers the spec lacks, in the gate's order and words.
        public var spec: [Gap]
        /// Once the spec is complete, the zones the gate would refuse the task for, in the order
        /// the task declares them: nil while the spec lacks an answer, or the zone map is unread.
        public var zones: [ZoneCheck]?
        /// What the core has not read to tell: what a complete spec's zones need, or the task's
        /// own answers for one left as the board holds it.
        public var unread: Unread?
        /// Nothing the board's rules ask is missing: the gate would take it now, and the board decides.
        public var ready: Bool

        /// The answers the console counts: "Spec n/5".
        public static let total = 5

        public init(score: Int, spec: [Gap] = [], zones: [ZoneCheck]? = nil, unread: Unread? = nil, ready: Bool) {
            self.score = score
            self.spec = spec
            self.zones = zones
            self.unread = unread
            self.ready = ready
        }

        /// The zones that wait on their owner, of those the gate would refuse the task for.
        public var waiting: [ZoneCheck] {
            (zones ?? []).filter { $0.why == .approval }
        }
    }

    /// One answer the spec lacks, as the gate asks for it.
    public struct Gap: Codable, Sendable, Equatable, Hashable {
        /// The spec's four answers, in the gate's order (pow/commitcycle apps/api/src/rules.ts, validateSpec).
        public enum Field: String, Codable, Sendable, CaseIterable, Hashable {
            case goal
            case nonGoals = "non_goals"
            case acceptanceCriteria = "acceptance_criteria"
            case affectedZones = "affected_zones"
        }

        public var field: Field
        /// The gate's own words.
        public var message: String

        public init(field: Field, message: String) {
            self.field = field
            self.message = message
        }
    }

    /// One zone the gate would refuse the task for, once its spec is complete.
    public struct ZoneCheck: Codable, Sendable, Equatable, Hashable {
        public enum Why: String, Codable, Sendable, CaseIterable, Hashable {
            /// The zone map does not hold it.
            case zone
            /// A high-risk zone declared for writing that its owner has not approved.
            case approval
        }

        /// The zone as the task declares it.
        public var zone: String
        public var why: Why
        /// The access request that already asks for it and waits on its owner.
        public var request: String?
        /// The gate's own words.
        public var message: String

        public init(zone: String, why: Why, request: String? = nil, message: String) {
            self.zone = zone
            self.why = why
            self.request = request
            self.message = message
        }
    }

    /// What the core has not read to tell whether the gate would take the task.
    public enum Unread: String, Codable, Sendable, CaseIterable, Hashable {
        /// The zone map, which the core reads while a window shows boards.
        case zones
        /// The task's access requests: an approval the core has not read may exist.
        case requests
        /// The task's own answers, for one the form leaves as the board holds it.
        case task
    }

    /// A scope form's answers as a person has typed them: the spec as the task would stand with
    /// the form sent. An answer left out, nil, is as the board holds it: the zones while they
    /// are as read, which the form sends only once changed, and a field it could not read whole.
    public struct Answers: Codable, Sendable, Equatable, Hashable {
        public var goal: String?
        public var nonGoals: String?
        public var acceptanceCriteria: [String]?
        public var affectedZones: [Zone]?
        public var qualityGate: String?

        /// A zone the answers declare, and how.
        public struct Zone: Codable, Sendable, Equatable, Hashable {
            public var id: String
            public var mode: BoardView.Mode

            public init(id: String, mode: BoardView.Mode) {
                self.id = id
                self.mode = mode
            }
        }

        public init(
            goal: String? = nil, nonGoals: String? = nil, acceptanceCriteria: [String]? = nil, affectedZones: [Zone]? = nil,
            qualityGate: String? = nil
        ) {
            self.goal = goal
            self.nonGoals = nonGoals
            self.acceptanceCriteria = acceptanceCriteria
            self.affectedZones = affectedZones
            self.qualityGate = qualityGate
        }

        enum CodingKeys: String, CodingKey {
            case goal
            case nonGoals = "non_goals"
            case acceptanceCriteria = "acceptance_criteria"
            case affectedZones = "affected_zones"
            case qualityGate = "quality_gate"
        }
    }

    /// The core's answer for a task's answers: the board, the task, and what the rules say.
    public struct Answer: Codable, Sendable, Equatable {
        /// `tenant/repo`.
        public var board: String
        public var task: String
        public var readiness: Readiness

        public init(board: String, task: String, readiness: Readiness) {
            self.board = board
            self.task = task
            self.readiness = readiness
        }
    }
}
