import Foundation

// The board's GitHub page and its proof queue (CC-36), as core/PROTOCOL.md describes it
// under "The GitHub page": how the board is wired to GitHub, the count of each status of the
// console's table, the rows that need a person, and the tasks waiting for proof. No address
// the board wrote is here: a pull request is `linked` when the core found the board's URL
// for it to be that number's on the board's repository, and the app makes the github.com
// address itself, from `repo`, the number and a commit's sha.

extension PageView {
    /// The statuses of the console's GitHub table, in its order.
    public enum GithubStatus: String, Codable, Sendable, CaseIterable {
        case needsYou = "needs_you"
        case closedOnMerge = "closed_on_merge"
        case paused
        case waitingPr = "waiting_pr"
        case unverified
    }

    /// The board's GitHub page.
    public struct GithubPage: Codable, Sendable, Equatable {
        /// The repository the board names, `owner/name`; nil when it has none connected.
        public var repo: String?
        public var app: GithubApp
        /// When the board last heard from GitHub's webhook. ISO 8601, in UTC.
        public var lastDeliveryAt: String?
        public var counts: GithubCounts
        public var needsYou: GithubList<NeedsYouRow>
        public var proofs: GithubList<ProofRow>

        public init(
            repo: String? = nil, app: GithubApp, lastDeliveryAt: String? = nil, counts: GithubCounts,
            needsYou: GithubList<NeedsYouRow>, proofs: GithubList<ProofRow>
        ) {
            self.repo = repo
            self.app = app
            self.lastDeliveryAt = lastDeliveryAt
            self.counts = counts
            self.needsYou = needsYou
            self.proofs = proofs
        }

        enum CodingKeys: String, CodingKey {
            case repo, app, counts, proofs
            case lastDeliveryAt = "last_delivery_at"
            case needsYou = "needs_you"
        }
    }

    /// The board's GitHub App: configured, installed on the repository (nil when GitHub could not say), and on which account.
    public struct GithubApp: Codable, Sendable, Equatable {
        public var configured: Bool
        public var installed: Bool?
        public var account: String?

        public init(configured: Bool, installed: Bool? = nil, account: String? = nil) {
            self.configured = configured
            self.installed = installed
            self.account = account
        }
    }

    /// How many rows of each status the board counts, 1,000 at most.
    public struct GithubCounts: Codable, Sendable, Equatable {
        public var needsYou: Int
        public var closedOnMerge: Int
        public var paused: Int
        public var waitingPr: Int
        public var unverified: Int

        public init(needsYou: Int = 0, closedOnMerge: Int = 0, paused: Int = 0, waitingPr: Int = 0, unverified: Int = 0) {
            self.needsYou = needsYou
            self.closedOnMerge = closedOnMerge
            self.paused = paused
            self.waitingPr = waitingPr
            self.unverified = unverified
        }

        public subscript(status: GithubStatus) -> Int {
            switch status {
            case .needsYou: needsYou
            case .closedOnMerge: closedOnMerge
            case .paused: paused
            case .waitingPr: waitingPr
            case .unverified: unverified
            }
        }

        enum CodingKeys: String, CodingKey {
            case paused, unverified
            case needsYou = "needs_you"
            case closedOnMerge = "closed_on_merge"
            case waitingPr = "waiting_pr"
        }
    }

    /// The first page of a list of the GitHub page, and whether the board has more.
    public struct GithubList<Row: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
        public var rows: [Row]
        public var more: Bool

        public init(rows: [Row], more: Bool = false) {
            self.rows = rows
            self.more = more
        }
    }

    /// A pull request that merged a task: its number, whether GitHub confirmed the merge,
    /// and whether it is the board's repository's, which the app may open on github.com.
    public struct GithubPr: Codable, Sendable, Equatable {
        public var number: Int
        public var verified: Bool?
        public var linked: Bool

        public init(number: Int, verified: Bool? = nil, linked: Bool) {
            self.number = number
            self.verified = verified
            self.linked = linked
        }
    }

    /// A task that merged and that the closing gate refused: a person decides.
    public struct NeedsYouRow: Codable, Sendable, Equatable {
        public var taskId: String
        public var title: String
        public var state: String
        public var at: String?
        /// The refusal as the console's table words it, such as "evidence missing: tests".
        public var reason: String
        /// The gate's words, whole.
        public var refusal: String?
        public var pr: GithubPr?

        public init(
            taskId: String, title: String, state: String, at: String? = nil, reason: String, refusal: String? = nil,
            pr: GithubPr? = nil
        ) {
            self.taskId = taskId
            self.title = title
            self.state = state
            self.at = at
            self.reason = reason
            self.refusal = refusal
            self.pr = pr
        }

        enum CodingKeys: String, CodingKey {
            case title, state, at, reason, refusal, pr
            case taskId = "task_id"
        }
    }

    /// Who can prove a task of the queue.
    public enum ProofWho: String, Codable, Sendable, CaseIterable {
        /// A verifier, an agent that checks the evidence, can prove its gate.
        case verifier
        /// Its gate is a person's call.
        case person
    }

    /// A proof's verdict.
    public enum ProofVerdict: String, Codable, Sendable, CaseIterable {
        case pass, fail, unclear
    }

    /// A task of the proof queue: merged, refused only for want of evidence, waiting for someone to look.
    public struct ProofRow: Codable, Sendable, Equatable {
        public var taskId: String
        public var title: String
        public var qualityGate: String
        public var who: ProofWho
        /// How many acceptance criteria it has.
        public var criteria: Int
        public var prs: Rows<MergedPr>
        public var lastProof: LastProof?

        public init(
            taskId: String, title: String, qualityGate: String, who: ProofWho, criteria: Int, prs: Rows<MergedPr>,
            lastProof: LastProof? = nil
        ) {
            self.taskId = taskId
            self.title = title
            self.qualityGate = qualityGate
            self.who = who
            self.criteria = criteria
            self.prs = prs
            self.lastProof = lastProof
        }

        enum CodingKeys: String, CodingKey {
            case title, who, criteria, prs
            case taskId = "task_id"
            case qualityGate = "quality_gate"
            case lastProof = "last_proof"
        }
    }

    /// A merged pull request of a task in the proof queue, and the commit it merged when it is the board's repository's.
    public struct MergedPr: Codable, Sendable, Equatable {
        public var number: Int
        public var linked: Bool
        public var sha: String?
        public var mergedAt: String?

        public init(number: Int, linked: Bool, sha: String? = nil, mergedAt: String? = nil) {
            self.number = number
            self.linked = linked
            self.sha = sha
            self.mergedAt = mergedAt
        }

        enum CodingKeys: String, CodingKey {
            case number, linked, sha
            case mergedAt = "merged_at"
        }
    }

    /// The last proof left on a task: its verdict, when, by whom, and the verifier that left it.
    public struct LastProof: Codable, Sendable, Equatable {
        public var verdict: ProofVerdict
        public var at: String?
        public var by: String?
        public var verifier: String?

        public init(verdict: ProofVerdict, at: String? = nil, by: String? = nil, verifier: String? = nil) {
            self.verdict = verdict
            self.at = at
            self.by = by
            self.verifier = verifier
        }
    }
}
