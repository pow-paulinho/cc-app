import Foundation

// The zones' owners and the board's settings (CC-34), as core/PROTOCOL.md describes them
// under "Pages": what is live on each zone of the map, the people who own the zones, and
// the repository's mode, its failure policy, its PR policy, where a verifier looks and the
// quality gates its tasks carry. The data only, as the rest of PageView.

extension PageView {
    // MARK: The zones' owners

    /// Whether a zone's owner is a member of the organization, as GET zone-owners says it
    /// (pow/commitcycle apps/api/src/zone-owners.ts).
    public enum Resolution: String, Codable, Sendable, CaseIterable {
        /// A member: a request against the zone reaches somebody who can answer it.
        case member
        /// An address that is not a member's.
        case stranger
        /// No owner, or cycle init's TODO@ placeholder.
        case unowned
        /// The board could not say.
        case unknown
    }

    /// Whether the board could say which owners are members: why not when it could not,
    /// and the organization's seats when it could.
    public struct ZoneOwners: Codable, Sendable, Equatable {
        public var determined: Bool
        public var reason: String?
        public var seats: Int?

        public init(determined: Bool, reason: String? = nil, seats: Int? = nil) {
            self.determined = determined
            self.reason = reason
            self.seats = seats
        }
    }

    /// A task that declared a zone, and whether it holds write access there now, or waits
    /// on the zone's owner.
    public struct DeclaredTask: Codable, Sendable, Equatable {
        public var taskId: String
        public var title: String
        public var state: String
        public var mode: BoardView.Mode
        public var granted: Bool
        public var waiting: Bool

        public init(taskId: String, title: String, state: String, mode: BoardView.Mode, granted: Bool = false, waiting: Bool = false) {
            self.taskId = taskId
            self.title = title
            self.state = state
            self.mode = mode
            self.granted = granted
            self.waiting = waiting
        }

        enum CodingKeys: String, CodingKey {
            case title, state, mode, granted, waiting
            case taskId = "task_id"
        }
    }

    /// A person who owns zones, or the zones nobody owns: an `owner` of "".
    public struct Owner: Codable, Sendable, Equatable {
        public var owner: String
        public var resolution: Resolution
        /// How many of its zones are rated high.
        public var highRisk: Int
        public var zones: Rows<OwnedZone>
        /// The requests waiting on its zones, newest first.
        public var waiting: Rows<WaitingRequest>

        public init(owner: String, resolution: Resolution, highRisk: Int, zones: Rows<OwnedZone>, waiting: Rows<WaitingRequest> = .init(rows: [])) {
            self.owner = owner
            self.resolution = resolution
            self.highRisk = highRisk
            self.zones = zones
            self.waiting = waiting
        }

        enum CodingKeys: String, CodingKey {
            case owner, resolution, zones, waiting
            case highRisk = "high_risk"
        }
    }

    /// A zone on its owner's row: how many tasks declared it, and how many requests wait on it.
    public struct OwnedZone: Codable, Sendable, Equatable {
        public var id: String
        public var name: String
        public var risk: BoardView.Risk
        public var defaultPolicy: BoardView.Policy
        public var declared: Int
        public var waiting: Int

        public init(id: String, name: String, risk: BoardView.Risk, defaultPolicy: BoardView.Policy, declared: Int = 0, waiting: Int = 0) {
            self.id = id
            self.name = name
            self.risk = risk
            self.defaultPolicy = defaultPolicy
            self.declared = declared
            self.waiting = waiting
        }

        enum CodingKeys: String, CodingKey {
            case id, name, risk, declared, waiting
            case defaultPolicy = "default_policy"
        }
    }

    /// A request waiting on an owner.
    public struct WaitingRequest: Codable, Sendable, Equatable {
        public var id: String
        public var taskId: String
        public var taskTitle: String?
        public var zoneId: String
        public var zoneName: String?
        public var mode: BoardView.Mode
        public var createdAt: String?

        public init(
            id: String, taskId: String, taskTitle: String? = nil, zoneId: String, zoneName: String? = nil, mode: BoardView.Mode,
            createdAt: String? = nil
        ) {
            self.id = id
            self.taskId = taskId
            self.taskTitle = taskTitle
            self.zoneId = zoneId
            self.zoneName = zoneName
            self.mode = mode
            self.createdAt = createdAt
        }

        enum CodingKeys: String, CodingKey {
            case id, mode
            case taskId = "task_id"
            case taskTitle = "task_title"
            case zoneId = "zone_id"
            case zoneName = "zone_name"
            case createdAt = "created_at"
        }
    }

    // MARK: The board's settings

    /// The board's settings: each part as the board answered it, or why it could not be read.
    public struct Settings: Codable, Sendable, Equatable {
        public var mode: Part<RepoMode>
        public var failurePolicy: Part<FailurePolicy>
        public var prPolicy: Part<PrPolicy>
        public var proof: Part<ProofConfig>
        public var gates: Part<Gates>

        public init(mode: Part<RepoMode>, failurePolicy: Part<FailurePolicy>, prPolicy: Part<PrPolicy>, proof: Part<ProofConfig>, gates: Part<Gates>) {
            self.mode = mode
            self.failurePolicy = failurePolicy
            self.prPolicy = prPolicy
            self.proof = proof
            self.gates = gates
        }

        enum CodingKeys: String, CodingKey {
            case mode, proof, gates
            case failurePolicy = "failure_policy"
            case prPolicy = "pr_policy"
        }
    }

    /// One part of the settings: what the board answered, with `state` "read", or the
    /// board's sentence for why it could not be read, with `state` "unread".
    public enum Part<Value: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
        case read(Value)
        case unread(message: String)

        enum CodingKeys: String, CodingKey {
            case state, message
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            switch try container.decode(String.self, forKey: .state) {
            case "read": self = .read(try Value(from: decoder))
            case "unread": self = .unread(message: try container.decode(String.self, forKey: .message))
            case let state:
                throw DecodingError.dataCorruptedError(forKey: .state, in: container, debugDescription: "a setting in state \(state)")
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .read(let value):
                try container.encode("read", forKey: .state)
                try value.encode(to: encoder)
            case .unread(let message):
                try container.encode("unread", forKey: .state)
                try container.encode(message, forKey: .message)
            }
        }

        /// What the board answered, when it could be read.
        public var value: Value? {
            if case .read(let value) = self { return value }
            return nil
        }
    }

    /// How the repository works (apps/api/src/repo-mode.ts), and whether a person chose it.
    public struct RepoMode: Codable, Sendable, Equatable {
        public enum Mode: String, Codable, Sendable, CaseIterable {
            case memory, governance
        }

        public var mode: Mode
        public var chosen: Bool

        public init(mode: Mode, chosen: Bool) {
            self.mode = mode
            self.chosen = chosen
        }
    }

    /// What the hook does when it cannot reach the board's core.
    public struct FailurePolicy: Codable, Sendable, Equatable {
        public enum Policy: String, Codable, Sendable, CaseIterable {
            case open, closed, reads, journal
        }

        public var policy: Policy

        public init(policy: Policy) {
            self.policy = policy
        }
    }

    /// Whether the repository's agents may open their task's pull request, and what never
    /// turns on whatever the switch says.
    public struct PrPolicy: Codable, Sendable, Equatable {
        public var prOpen: Bool
        public var githubRepo: String?
        public var credential: String?
        public var never: Rows<String>

        public init(prOpen: Bool, githubRepo: String? = nil, credential: String? = nil, never: Rows<String>) {
            self.prOpen = prOpen
            self.githubRepo = githubRepo
            self.credential = credential
            self.never = never
        }

        enum CodingKeys: String, CodingKey {
            case credential, never
            case prOpen = "pr_open"
            case githubRepo = "github_repo"
        }
    }

    /// Where a verifier looks, by its labels alone, the note beside them, and the checks a
    /// CI close requires: the board's proof settings (proofs.ts, ProofConfig), not a task's
    /// proof.
    public struct ProofConfig: Codable, Sendable, Equatable {
        public var urlLabels: Rows<String>
        public var notes: String?
        public var ciRequired: Rows<String>

        public init(urlLabels: Rows<String>, notes: String? = nil, ciRequired: Rows<String>) {
            self.urlLabels = urlLabels
            self.notes = notes
            self.ciRequired = ciRequired
        }

        enum CodingKeys: String, CodingKey {
            case notes
            case urlLabels = "url_labels"
            case ciRequired = "ci_required"
        }
    }

    /// How many of the board's tasks carry each quality gate, the most carried first.
    public struct Gates: Codable, Sendable, Equatable {
        public struct Count: Codable, Sendable, Equatable {
            public var gate: String
            public var tasks: Int

            public init(gate: String, tasks: Int) {
                self.gate = gate
                self.tasks = tasks
            }
        }

        public var tasks: Int
        public var counts: Rows<Count>

        public init(tasks: Int, counts: Rows<Count>) {
            self.tasks = tasks
            self.counts = counts
        }
    }
}
