import Foundation

// The moves of a task (CC-40), as core/PROTOCOL.md describes them under "Moving a task": the
// typed fields of each action. The data only: which move a page offers is decided in
// CCStudioModel, and only the confirmation sheet sends one.

extension BoardWrite {
    /// A move of a task, with its fields. The first six go with the board's machine key; a
    /// check and a close are a reviewer's, and go with the session of the person signed in, as
    /// a cancel the board takes only from a person does (CC-74).
    public enum Move: Sendable, Hashable {
        /// Todo to In Progress: the branch the session will use, or nil for the gate's own; the
        /// folder it works in, which the grant names as its holder, or nil.
        case start(task: String, branch: String?, checkout: String?)
        /// In Progress to Todo, with what it waits for.
        case pause(task: String, reason: String)
        /// Triage, Todo or In Progress to Canceled, with why.
        case cancel(task: String, reason: String)
        /// In Progress to In Review, with the final report.
        case handIn(task: String, note: String)
        /// The grant's time again.
        case renew(task: String)
        /// In Review back to In Progress, with what has to change.
        case sendBack(task: String, reason: String)
        /// A criterion, by its place from 1, checked or checked no more.
        case check(task: String, criterion: Int, checked: Bool)
        /// In Review to Done: the evidence's links, and an override's reason when the gate asked for one.
        case close(task: String, evidence: [String], override: String?)
        /// CC-74: to Canceled, with why, as the person signed in: the cancel the board refused the
        /// machine key as a person's to make, which the person confirmed again.
        case cancelAsPerson(task: String, reason: String)

        /// The action these fields are of.
        public var action: Action {
            switch self {
            case .start: .taskStart
            case .pause: .taskPause
            case .cancel: .taskCancel
            case .handIn: .taskHandIn
            case .renew: .taskRenew
            case .sendBack: .taskSendBack
            case .check: .taskCheck
            case .close: .taskClose
            case .cancelAsPerson: .taskCancelPerson
            }
        }

        /// The task it moves, as `CC-14`.
        public var task: String {
            switch self {
            case .start(let task, _, _), .pause(let task, _), .cancel(let task, _), .handIn(let task, _), .renew(let task),
                .sendBack(let task, _), .check(let task, _, _), .close(let task, _, _), .cancelAsPerson(let task, _):
                task
            }
        }

        /// Whether it is a reviewer's, which the board refuses to a machine key.
        public var isReviewers: Bool {
            switch self {
            case .check, .close: true
            case .start, .pause, .cancel, .handIn, .renew, .sendBack, .cancelAsPerson: false
            }
        }

        /// Whether it goes with the session of the person signed in, never the machine key: a
        /// reviewer's, or a cancel the board takes only from a person (CC-74).
        public var isPersons: Bool {
            action.credential == .person
        }

        /// The fields as they go: the action's only, none empty.
        struct Wire: Codable {
            var task: String
            var branch: String?
            var checkout: String?
            var reason: String?
            var note: String?
            var criterion: Int?
            var checked: Bool?
            var evidence: [String]?
            var override: String?
        }

        /// The fields of `action`, as the core reads them.
        public init(_ action: Action, from decoder: any Decoder) throws {
            let wire = try Wire(from: decoder)
            let missing = DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not the fields of \(action.rawValue)"))
            switch action {
            case .taskStart: self = .start(task: wire.task, branch: wire.branch, checkout: wire.checkout)
            case .taskPause, .taskCancel, .taskSendBack:
                guard let reason = wire.reason else { throw missing }
                self = action == .taskPause ? .pause(task: wire.task, reason: reason)
                    : action == .taskCancel ? .cancel(task: wire.task, reason: reason) : .sendBack(task: wire.task, reason: reason)
            case .taskHandIn:
                guard let note = wire.note else { throw missing }
                self = .handIn(task: wire.task, note: note)
            case .taskRenew: self = .renew(task: wire.task)
            case .taskCheck:
                guard let criterion = wire.criterion, let checked = wire.checked else { throw missing }
                self = .check(task: wire.task, criterion: criterion, checked: checked)
            case .taskClose:
                guard let evidence = wire.evidence else { throw missing }
                self = .close(task: wire.task, evidence: evidence, override: wire.override)
            // CC-74
            case .taskCancelPerson:
                guard let reason = wire.reason else { throw missing }
                self = .cancelAsPerson(task: wire.task, reason: reason)
            case .taskAmend: throw missing
            case .accessDecide, .taskCreate, .taskFile, .taskScope, .taskTodo, .taskInterview, .accessRequest, .accessDecidePerson: throw missing
            // CC-39: a plan's writes are not moves.
            case .planCreate, .planChange, .planPropose, .planLink, .planUnlink, .planChangePerson, .planActivate, .planClose, .planExit,
                .planDecide, .planConfirm, .planLinkPerson, .planUnlinkPerson:
                throw missing
            // CC-41: an owner's administration has fields of its own (BoardWrite.AdminFields).
            case .settingsMode, .settingsFailurePolicy, .settingsPrPolicy, .settingsProof, .zonesEdit, .memberAdd, .memberRole,
                .memberRemove, .machineRevoke, .pairApprove, .pairInvite, .pairConnector:
                throw missing
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var wire = Wire(task: task)
            switch self {
            case .start(_, let branch, let checkout):
                wire.branch = branch
                wire.checkout = checkout
            case .pause(_, let reason), .cancel(_, let reason), .sendBack(_, let reason), .cancelAsPerson(_, let reason): wire.reason = reason
            case .handIn(_, let note): wire.note = note
            case .renew: break
            case .check(_, let criterion, let checked):
                wire.criterion = criterion
                wire.checked = checked
            case .close(_, let evidence, let override):
                wire.evidence = evidence
                wire.override = override
            }
            try wire.encode(to: encoder)
        }
    }

    /// The most characters of a reason a move sends: one line (the core's MOVE_TEXT.reason).
    public static let moveReasonLength = 500
    /// The most characters of a hand-in's note: what the board keeps.
    public static let moveNoteLength = 20_000
    /// The most characters of a start's branch.
    public static let moveBranchLength = 200
    /// The most characters of a start's checkout.
    public static let moveCheckoutLength = 1_000
    /// The most links a close gives as evidence, and the most characters of each.
    public static let closeEvidenceCount = 20
    public static let closeEvidenceLength = 500
    /// The most characters of an override's reason.
    public static let overrideLength = 1_000
}
