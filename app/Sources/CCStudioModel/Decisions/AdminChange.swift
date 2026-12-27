import CCBoardView
import Foundation

// An owner's administration (CC-41): each change a person proposes on the Settings page, the
// zone map, the Members and Machines pages and the pairing window, before anything is sent.
// It goes through the same confirmation as a decision (WriteConfirmation.swift): shown in the
// sheet, confirmed behind Touch ID or the Mac's password, sent once with the person's
// session, never retried. Whether the person may is the board's to say, and its refusal is
// shown word for word.

/// One change of an owner's administration, with what the sheet shows of it.
public enum AdminChange: Hashable, Sendable {
    /// How the repository works.
    case mode(PageView.RepoMode.Mode)
    /// What the hook does when it cannot reach the board's core.
    case failurePolicy(PageView.FailurePolicy.Policy)
    /// Whether agents open pull requests.
    case prOpen(Bool)
    /// The GitHub repository pull requests go to: `owner/name`.
    case githubRepo(String)
    /// The name of the credential binding pull requests are opened with: never a secret.
    case prCredential(String)
    /// Where a verifier looks: an address added under its label, or put in place of the one
    /// with that label.
    case addProofURL(label: String, url: String)
    /// Where a verifier looks: the address with this label removed.
    case removeProofURL(label: String)
    /// The proof settings' note, whole.
    case proofNotes(String)
    /// The checks a CI close requires, whole.
    case proofChecks([String])
    /// One zone of the board's copy of the zone map changed.
    case zone(ZoneEdit)
    /// A member added to the organization.
    case addMember(email: String, role: AdminRead.Member.Role)
    /// A member's role changed.
    case memberRole(AdminRead.Member, role: AdminRead.Member.Role)
    /// A member removed, and the machines they paired revoked with them.
    case removeMember(AdminRead.Member)
    /// A machine paired with the board revoked.
    case revokeMachine(AdminRead.Machine)
    /// A machine's pairing code confirmed into the board. `base`: the board's service, while
    /// this Mac pairs with a board the core holds no key for.
    case approveCode(String, base: String?)
    /// An invite ticket made: a pairing approved as it is made.
    case invite(label: String)
    /// A connector made for an AI client: a machine of the board's, as one URL, named after the
    /// client and the repository as the console names it (CC-82).
    case connector(SetupClient)

    /// One zone's change: only what is set changes, the rest of the zone and the map stay.
    public struct ZoneEdit: Hashable, Sendable {
        public var zone: String
        public var risk: BoardView.Risk?
        public var policy: BoardView.Policy?
        public var owner: String?
        public var addPaths: [String]
        public var removePaths: [String]

        public init(
            zone: String, risk: BoardView.Risk? = nil, policy: BoardView.Policy? = nil, owner: String? = nil, addPaths: [String] = [],
            removePaths: [String] = []
        ) {
            self.zone = zone
            self.risk = risk
            self.policy = policy
            self.owner = owner
            self.addPaths = addPaths
            self.removePaths = removePaths
        }

        /// Whether it changes anything.
        public var isEmpty: Bool { risk == nil && policy == nil && owner == nil && addPaths.isEmpty && removePaths.isEmpty }
    }

    /// The label CC gives an invite ticket, as the console names this Mac's own pairing. A
    /// connector is named after its client (CC-82, ``SetupClient/connectorLabel(repo:)``).
    public static let inviteLabel = "Invited from CC for Mac"

    /// Whether it takes something away: a member, a machine, an address. Its button is a
    /// destructive one.
    public var takesAway: Bool {
        switch self {
        case .removeMember, .revokeMachine, .removeProofURL: true
        default: false
        }
    }

    /// Whether the board's answer carries what it made: board.mint's, shown once.
    public var isMint: Bool {
        switch self {
        case .invite, .connector: true
        default: false
        }
    }

    /// What the core is asked to send: the action and its fields, never a method or a path.
    public func params(board: BoardName) -> BoardWrite.Params {
        var fields = BoardWrite.AdminFields()
        let action: BoardWrite.Action
        switch self {
        case .mode(let mode):
            action = .settingsMode
            fields.mode = mode.rawValue
        case .failurePolicy(let policy):
            action = .settingsFailurePolicy
            fields.policy = policy.rawValue
        case .prOpen(let open):
            action = .settingsPrPolicy
            fields.prOpen = open
        case .githubRepo(let repo):
            action = .settingsPrPolicy
            fields.githubRepo = repo
        case .prCredential(let name):
            action = .settingsPrPolicy
            fields.credential = name
        case .addProofURL(let label, let url):
            action = .settingsProof
            fields.addUrl = BoardWrite.ProofURL(label: label, url: url)
        case .removeProofURL(let label):
            action = .settingsProof
            fields.removeUrl = label
        case .proofNotes(let notes):
            action = .settingsProof
            fields.notes = notes
        case .proofChecks(let checks):
            action = .settingsProof
            fields.ciRequired = checks
        case .zone(let edit):
            action = .zonesEdit
            fields.zone = edit.zone
            fields.risk = edit.risk?.rawValue
            fields.defaultPolicy = edit.policy?.rawValue
            fields.owner = edit.owner
            fields.addPaths = edit.addPaths.isEmpty ? nil : edit.addPaths
            fields.removePaths = edit.removePaths.isEmpty ? nil : edit.removePaths
        case .addMember(let email, let role):
            action = .memberAdd
            fields.email = email
            fields.role = role.rawValue
        case .memberRole(let member, let role):
            action = .memberRole
            fields.member = member.userId
            fields.role = role.rawValue
        case .removeMember(let member):
            action = .memberRemove
            fields.member = member.userId
        case .revokeMachine(let machine):
            action = .machineRevoke
            fields.machine = machine.id
        case .approveCode(let code, let base):
            action = .pairApprove
            fields.code = code
            fields.base = base
        case .invite(let label):
            action = .pairInvite
            fields.label = label
        case .connector(let client):
            action = .pairConnector
            fields.label = client.connectorLabel(repo: board.repo)
        }
        return BoardWrite.Params(board: board.description, action: action, fields: fields)
    }

    /// What the system's Touch ID prompt says CC is trying to do, after "CC is trying to".
    public func authenticationReason(board: BoardName) -> String {
        switch self {
        case .mode(let mode): "set \(board)'s mode to \(mode.rawValue)"
        case .failurePolicy(let policy): "set \(board)'s failure policy to \(policy.rawValue)"
        case .prOpen(let open): "turn \(open ? "on" : "off") agent pull requests on \(board)"
        case .githubRepo(let repo): "connect \(board) to the GitHub repository \(repo)"
        case .prCredential(let name): "set \(board)'s pull request credential to \(name)"
        case .addProofURL(let label, _): "add where a verifier looks, \(label), on \(board)"
        case .removeProofURL(let label): "remove where a verifier looks, \(label), on \(board)"
        case .proofNotes: "change the proof notes of \(board)"
        case .proofChecks: "change the checks a CI close requires on \(board)"
        case .zone(let edit): "change the zone \(edit.zone) on \(board)"
        case .addMember(let email, let role): "add \(email) to \(board.tenant) as \(role == .owner ? "an owner" : "a member")"
        case .memberRole(let member, let role): "make \(member.email) \(role == .owner ? "an owner" : "a member") of \(board.tenant)"
        case .removeMember(let member): "remove \(member.email) from \(board.tenant)"
        case .revokeMachine(let machine): "revoke the machine \(machine.label.isEmpty ? machine.id : machine.label) of \(board)"
        case .approveCode(let code, _): "confirm the pairing code \(code) for \(board)"
        case .invite: "make an invite ticket for \(board)"
        case .connector(let client): "make a connector for \(client.label) on \(board)"
        }
    }
}

/// A credential the board made (CC-41): an invite ticket, or a connector's URL. Shown once in
/// the sheet, with Copy, and nowhere else: nothing prints it, and nothing keeps it once the
/// sheet closes.
public struct MadeCredential: Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public enum Kind: String, Hashable, Sendable {
        case ticket, connector
    }

    public let kind: Kind
    /// The ticket, or the connector's URL: the secret itself.
    public let value: String
    /// A ticket's expiry, ISO 8601.
    public let expiresAt: String?
    /// A connector's machine id in the board's list (CC-82): the first 12 hex digits of its key's
    /// SHA-256, which the list shows every member. Not secret: the page waits for its first call
    /// by it, and keeps it.
    public let machine: String?

    public init(kind: Kind, value: String, expiresAt: String? = nil, machine: String? = nil) {
        self.kind = kind
        self.value = value
        self.expiresAt = expiresAt
        self.machine = machine
    }

    public var description: String { "a \(kind.rawValue), redacted" }
    public var debugDescription: String { "MadeCredential(\(description))" }
    public var customMirror: Mirror { Mirror(self, children: ["kind": kind.rawValue, "value": "redacted", "machine": machine ?? "none"]) }
}
