import Foundation

// A write to a board (CC-29), as core/PROTOCOL.md describes it under "Writes": one action of
// a closed list, with its typed fields, never a method or a path. The data only, with no
// core: CCCoreLink makes this the `board.write` method, and only the confirmation a person
// passes behind Touch ID or the Mac's password reaches it (CCStudioModel's WriteConfirmation).

/// board.write: one write a person confirmed, and how it ended. CCCoreLink makes this the
/// `board.write` method.
public enum BoardWrite: Sendable {
    /// The writes the core can send: a closed list, which the core maps to its requests.
    public enum Action: String, Codable, Sendable, CaseIterable, Hashable {
        /// Approve or deny a pending access request, recorded "via mac".
        case accessDecide = "access.decide"
        // CC-39: plans (PlanWrites.swift). With the machine key:
        /// A new plan from Markdown, a draft until a person activates it.
        case planCreate = "plan.create"
        /// A change to a draft.
        case planChange = "plan.change"
        /// A proposal to change a plan.
        case planPropose = "plan.propose"
        /// A task put on a plan's item, or on the plan as unplanned work.
        case planLink = "plan.link"
        /// A task taken out of its plan.
        case planUnlink = "plan.unlink"
        // And a person's, with the session of the person signed in on this Mac:
        /// A change to an active plan or a draft, with the person's choices for each task it touches.
        case planChangePerson = "plan.change.person"
        /// A draft made the plan.
        case planActivate = "plan.activate"
        /// The plan closed, achieved or abandoned.
        case planClose = "plan.close"
        /// An exit criterion checked, or checked no more.
        case planExit = "plan.exit"
        /// A proposal accepted, or rejected with why.
        case planDecide = "plan.decide"
        /// Finished work said to satisfy its item as it reads now.
        case planConfirm = "plan.confirm"
        /// A hold settled by putting the task on an item or on the plan, or finished work placed.
        case planLinkPerson = "plan.link.person"
        /// A hold settled by taking the task out of the plan.
        case planUnlinkPerson = "plan.unlink.person"
    }

    /// A decision on an access request, as the board spells it.
    public enum Decision: String, Codable, Sendable, CaseIterable, Hashable {
        case approved, denied
    }

    /// The fields of ``Action/accessDecide``: which request, and the decision.
    public struct DecideFields: Codable, Sendable, Hashable {
        /// The access request's id, as `REQ-7`.
        public var request: String
        public var decision: Decision

        public init(request: String, decision: Decision) {
            self.request = request
            self.decision = decision
        }
    }

    /// An action's typed fields, one case for each action: the action is the case's.
    public enum Fields: Sendable, Hashable {
        case accessDecide(DecideFields)
        // CC-39.
        case plan(PlanFields)

        /// The action these fields are of.
        public var action: Action {
            switch self {
            case .accessDecide: .accessDecide
            case .plan(let fields): fields.action
            }
        }
    }

    /// What the app asks the core to send: the board, the action and its fields.
    public struct Params: Codable, Sendable, Hashable {
        /// `tenant/repo`.
        public var board: String
        public var fields: Fields
        /// The action, which its fields say.
        public var action: Action { fields.action }

        public init(board: String, fields: Fields) {
            self.board = board
            self.fields = fields
        }

        /// Approve or deny `request` on `board`.
        public static func decide(board: String, request: String, decision: Decision) -> Params {
            Params(board: board, fields: .accessDecide(DecideFields(request: request, decision: decision)))
        }

        enum CodingKeys: String, CodingKey {
            case board, action, fields
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            board = try container.decode(String.self, forKey: .board)
            switch try container.decode(Action.self, forKey: .action) {
            case .accessDecide: fields = .accessDecide(try container.decode(DecideFields.self, forKey: .fields))
            case let action: fields = .plan(try PlanFields.decode(action, from: container.superDecoder(forKey: .fields)))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(board, forKey: .board)
            try container.encode(action, forKey: .action)
            switch fields {
            case .accessDecide(let fields): try container.encode(fields, forKey: .fields)
            case .plan(let fields): try fields.encode(to: container.superEncoder(forKey: .fields))
            }
        }
    }

    /// How a write ended, as the core answers it.
    public struct Answer: Codable, Sendable, Equatable {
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
        // CC-39: what a plan write made or changed.
        /// Done: the task a plan write linked, took out or confirmed.
        public var task: String?
        /// Done: the plan it made or changed, as `P-3`.
        public var plan: String?
        /// Done: the plan's revision now.
        public var rev: Int?
        /// Done: the number of the proposal it made or decided.
        public var proposal: Int?
        /// Done: each task whose consequence of a change could not land, in the board's words.
        public var failed: [PlanFailure]?

        public init(
            board: String, action: Action, status: Status, recordedBy: String? = nil, http: Int? = nil, message: String? = nil,
            sent: Bool? = nil, task: String? = nil, plan: String? = nil, rev: Int? = nil, proposal: Int? = nil,
            failed: [PlanFailure]? = nil
        ) {
            self.board = board
            self.action = action
            self.status = status
            self.recordedBy = recordedBy
            self.http = http
            self.message = message
            self.sent = sent
            self.task = task
            self.plan = plan
            self.rev = rev
            self.proposal = proposal
            self.failed = failed
        }

        enum CodingKeys: String, CodingKey {
            case board, action, status, http, message, sent
            case recordedBy = "recorded_by"
            case task, plan, rev, proposal, failed
        }
    }

    /// The most characters of the board's own words a refusal carries: the core's 2,000.
    public static let refusalLength = 2_000
}
