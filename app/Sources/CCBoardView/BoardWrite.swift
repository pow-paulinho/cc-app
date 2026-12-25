import Foundation

// A write to a board (CC-29), as core/PROTOCOL.md describes it under "Writes": one action of
// a closed list, with its typed fields, never a method or a path. The data only, with no
// core: CCCoreLink makes this the `board.write` method, and only the confirmation a person
// passes behind Touch ID or the Mac's password reaches it (CCStudioModel's WriteConfirmation).
//
// CC-41 adds an owner's administration, under "An owner's administration": the board's
// settings and its copy of the zone map, its members and machines, a pairing code confirmed,
// and an invite ticket or a connector made, which `board.mint` sends and answers in secret.

/// board.write: one write a person confirmed, and how it ended. CCCoreLink makes this the
/// `board.write` method.
public enum BoardWrite: Sendable {
    /// The writes the core can send: a closed list, which the core maps to its requests.
    public enum Action: String, Codable, Sendable, CaseIterable, Hashable {
        /// Approve or deny a pending access request, recorded "via mac".
        case accessDecide = "access.decide"
        // CC-41: an owner's administration, each with a person's session.
        case settingsMode = "settings.mode"
        case settingsFailurePolicy = "settings.failure_policy"
        case settingsPrPolicy = "settings.pr_policy"
        case settingsProof = "settings.proof"
        case zonesEdit = "zones.edit"
        case memberAdd = "member.add"
        case memberRole = "member.role"
        case memberRemove = "member.remove"
        case machineRevoke = "machine.revoke"
        case pairApprove = "pair.approve"
        /// An invite ticket: board.mint, whose answer is secret.
        case pairInvite = "pair.invite"
        /// A connector: board.mint, whose answer is secret.
        case pairConnector = "pair.connector"

        /// Whether `board.mint` sends it, and its answer carries what the board made (CC-41).
        public var isMint: Bool { self == .pairInvite || self == .pairConnector }
    }

    /// A decision on an access request, as the board spells it.
    public enum Decision: String, Codable, Sendable, CaseIterable, Hashable {
        case approved, denied
    }

    /// The fields of an action: for ``Action/accessDecide``, which request and the decision;
    /// for CC-41's, those its row names. Only the action's are set.
    public struct Fields: Codable, Sendable, Hashable {
        /// The access request's id, as `REQ-7`.
        public var request: String?
        public var decision: Decision?

        public init(request: String, decision: Decision) {
            self.request = request
            self.decision = decision
        }

        // CC-41: an owner's administration.
        /// settings.mode: `memory` or `governance`.
        public var mode: String?
        /// settings.failure_policy: `open`, `closed`, `reads` or `journal`.
        public var policy: String?
        /// settings.pr_policy: whether agents open pull requests.
        public var prOpen: Bool?
        /// settings.pr_policy: `owner/name`.
        public var githubRepo: String?
        /// settings.pr_policy: a `CC_*` binding's name, never a secret.
        public var credential: String?
        /// settings.proof: the note, whole.
        public var notes: String?
        /// settings.proof: the checks a CI close requires, whole.
        public var ciRequired: [String]?
        /// settings.proof: an address added, or put in place of the one with its label.
        public var addUrl: ProofURL?
        /// settings.proof: the label of an address removed.
        public var removeUrl: String?
        /// zones.edit: the zone's id.
        public var zone: String?
        public var risk: String?
        public var defaultPolicy: String?
        /// zones.edit: the owner's email.
        public var owner: String?
        public var addPaths: [String]?
        public var removePaths: [String]?
        /// member.add: the address.
        public var email: String?
        /// member.add and member.role: `owner` or `member`.
        public var role: String?
        /// member.role and member.remove: the member's user id.
        public var member: String?
        /// machine.revoke: the machine's 12 hex digits.
        public var machine: String?
        /// pair.approve: the code, `XXXX-XXXX`.
        public var code: String?
        /// pair.approve: the board's service, while this Mac pairs with a board the core holds no key for.
        public var base: String?
        /// pair.invite and pair.connector: what the machine is called.
        public var label: String?

        /// The fields of one of CC-41's actions: none set but those given.
        public init() {}

        enum CodingKeys: String, CodingKey {
            case request, decision
            case mode, policy, credential, notes, zone, risk, owner, email, role, member, machine, code, base, label
            case prOpen = "pr_open"
            case githubRepo = "github_repo"
            case ciRequired = "ci_required"
            case addUrl = "add_url"
            case removeUrl = "remove_url"
            case defaultPolicy = "default_policy"
            case addPaths = "add_paths"
            case removePaths = "remove_paths"
        }
    }

    /// An address where a verifier looks, by its label (CC-41).
    public struct ProofURL: Codable, Sendable, Hashable {
        public var label: String
        public var url: String

        public init(label: String, url: String) {
            self.label = label
            self.url = url
        }
    }

    /// What the app asks the core to send: the board, the action and its fields.
    public struct Params: Codable, Sendable, Hashable {
        /// `tenant/repo`.
        public var board: String
        public var action: Action
        public var fields: Fields

        public init(board: String, action: Action, fields: Fields) {
            self.board = board
            self.action = action
            self.fields = fields
        }

        /// Approve or deny `request` on `board`.
        public static func decide(board: String, request: String, decision: Decision) -> Params {
            Params(board: board, action: .accessDecide, fields: Fields(request: request, decision: decision))
        }
    }

    /// How a write ended, as the core answers it. board.mint's answer carries what the board
    /// made, which nothing prints: its description, its debug description and its mirror say
    /// only that it is there (CC-41).
    public struct Answer: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
        CustomReflectable
    {
        public enum Status: String, Codable, Sendable, CaseIterable {
            /// The board did it.
            case done
            /// The board refused it, in its own words.
            case refused
            /// No usable answer: `sent` says whether it left the Mac.
            case failed
        }

        public var board: String
        public var action: Action
        public var status: Status
        /// Done: the name the board recorded, when its answer said one.
        public var recordedBy: String?
        /// Refused: the board's HTTP status, a 4xx.
        public var http: Int?
        /// Refused: the board's own words, whole. Failed: the core's.
        public var message: String?
        /// Failed: whether the request left the Mac, so that the board may have done it.
        public var sent: Bool?
        // CC-41
        /// Done: what the board said beside it, such as that an address was a member already.
        public var note: String?
        /// board.mint's pair.invite, done: the ticket, a poll token `cycle connect` takes once.
        public var ticket: String?
        /// board.mint's pair.invite, done: when the ticket expires.
        public var expiresAt: String?
        /// board.mint's pair.connector, done: the connector's URL, which carries a machine key.
        public var url: String?

        public init(
            board: String, action: Action, status: Status, recordedBy: String? = nil, http: Int? = nil, message: String? = nil,
            sent: Bool? = nil, note: String? = nil, ticket: String? = nil, expiresAt: String? = nil, url: String? = nil
        ) {
            self.board = board
            self.action = action
            self.status = status
            self.recordedBy = recordedBy
            self.http = http
            self.message = message
            self.sent = sent
            self.note = note
            self.ticket = ticket
            self.expiresAt = expiresAt
            self.url = url
        }

        enum CodingKeys: String, CodingKey {
            case board, action, status, http, message, sent, note, ticket, url
            case recordedBy = "recorded_by"
            case expiresAt = "expires_at"
        }

        public var description: String {
            let made = ticket != nil || url != nil ? ", what it made redacted" : ""
            return "\(action.rawValue) on \(board) \(status.rawValue)\(http.map { " (\($0))" } ?? "")\(made)"
        }

        public var debugDescription: String { "BoardWrite.Answer(\(description))" }

        public var customMirror: Mirror {
            Mirror(
                self,
                children: [
                    "board": board, "action": action.rawValue, "status": status.rawValue, "http": http ?? 0, "message": message ?? "",
                    "made": ticket != nil || url != nil ? "redacted" : "none",
                ])
        }
    }

    /// The most characters of the board's own words a refusal carries: the core's 2,000.
    public static let refusalLength = 2_000
}
