import CCBoardView
import CCSessions
import Foundation

// The one place a decision made in the app goes through (CC-29). A press of Approve or Deny
// proposes one write; the sheet shows what it is, where it goes and the name the board will
// record; Touch ID or the Mac's password confirms it; and only then is it sent, once. Cancel,
// Escape, a cancelled or failed Touch ID send nothing. One at a time: there is no bulk, no
// "always", no queue and no retry.
//
// Nothing else in the app can send a write. The core's write takes a ``ConfirmedWrite``,
// through ``WriteSending``, and only this file makes one, and only after the person's
// authentication passed. A test reads every source file of the app to hold it so. Since CC-60
// the same holds for a session's start on this Mac: the core's `session.start` takes a
// confirmed write too, and nothing else.

/// A write a person proposed from a page, before anything is sent: approve or deny one
/// access request on one board; or, since CC-38, one of a task's writes before the gate, or
/// an access request (``TaskWrite``); since CC-40, one move of a task (``TaskMove``); since
/// CC-39, one of a plan's writes (``PlanWrite``); one change of an owner's administration
/// (CC-41); or, since CC-60, a scoped task's session to start on this Mac through the gate
/// (``SessionStartWrite``), which the core makes and the board does not.
public struct ProposedWrite: Hashable, Sendable {
    /// The access request, as the page read it.
    public struct Request: Hashable, Sendable {
        public var id: String
        public var taskId: String
        public var taskTitle: String?
        public var zoneId: String
        public var zoneName: String?
        public var mode: BoardView.Mode
        public var reason: String
        public var alternative: String
        public var requestedBy: String
        /// The zone's owner, as the zone map names it, when the page read it (CC-37).
        public var zoneOwner: String?

        public init(
            id: String, taskId: String, taskTitle: String? = nil, zoneId: String, zoneName: String? = nil, mode: BoardView.Mode,
            reason: String, alternative: String = "", requestedBy: String, zoneOwner: String? = nil
        ) {
            self.id = id
            self.taskId = taskId
            self.taskTitle = taskTitle
            self.zoneId = zoneId
            self.zoneName = zoneName
            self.mode = mode
            self.reason = reason
            self.alternative = alternative
            self.requestedBy = requestedBy
            self.zoneOwner = zoneOwner
        }

        /// The request as a page row read it.
        public init(_ request: PageView.Request) {
            self.init(
                id: request.id, taskId: request.taskId, taskTitle: request.taskTitle, zoneId: request.zoneId,
                zoneName: request.zoneName, mode: request.mode, reason: request.reason, alternative: request.alternative,
                requestedBy: request.requestedBy, zoneOwner: request.zoneOwner)
        }
    }

    /// Who the decision is made as (CC-37).
    public enum Decider: Hashable, Sendable {
        /// The paired Mac, with the board's machine key: the board records whoever paired it (CC-29).
        case pairedMac
        /// The person signed in on this Mac, with their session: the board records them.
        /// `ownsOrganization`: whether they own the board's organization, as of their sign-in.
        case person(email: String, ownsOrganization: Bool)

        /// The signed-in person's address, when the decision is theirs.
        public var email: String? {
            if case .person(let email, _) = self { return email }
            return nil
        }
    }

    /// What the write is.
    public enum Kind: Hashable, Sendable {
        /// Approve or deny an access request (CC-29).
        case decide(Request, BoardWrite.Decision)
        /// A task's write before the gate, or an access request (CC-38).
        case task(TaskWrite)
        /// A move of a task (CC-40).
        case move(TaskMove)
        /// One of a plan's writes (CC-39).
        case plan(PlanWrite)
        /// One change of an owner's administration, with the person's session (CC-41).
        case admin(AdminChange)
        /// A scoped task's session, started on this Mac through the gate (CC-60): the core's
        /// `session.start`, never a write to the board.
        case session(SessionStartWrite)
        /// A new project, or a repository added to one, as the person signed in (CC-75): the
        /// core's `account.write`, to the board's service rather than a board.
        case project(ProjectWrite)
    }

    /// What the core is asked to do with a confirmed write (CC-60): send it to the board, or
    /// start a session on this Mac. Never a method or a path.
    public enum Call: Hashable, Sendable {
        /// The board's write: the action and its fields. The action names the credential.
        case boardWrite(BoardWrite.Params)
        /// A session's start through the gate, on this Mac.
        case sessionStart(SessionStart.Params)
        /// CC-75: a new project, or a repository added to one, as the person signed in.
        case accountWrite(AccountWrite.Params)
    }

    public var board: BoardName
    public var kind: Kind
    /// Who decides an access request: the paired Mac unless a person is signed in (CC-37). A
    /// task's write is the paired Mac's, with the board's machine key, as a plan's is; a plan's
    /// person step is the signed-in person's (CC-39).
    public var decider: Decider
    /// How long an approval made as a person opens the zone for (CC-37). A denial, and a
    /// decision of the paired Mac, opens nothing for any time: until the task closes.
    public var timeBox: BoardWrite.TimeBox

    public init(
        board: BoardName, request: Request, decision: BoardWrite.Decision, decider: Decider = .pairedMac,
        timeBox: BoardWrite.TimeBox = ProposedWrite.defaultTimeBox
    ) {
        self.board = board
        self.kind = .decide(request, decision)
        self.decider = decider
        self.timeBox = timeBox
    }

    /// A task's write before the gate, or an access request (CC-38): the paired Mac's.
    public init(board: BoardName, task: TaskWrite) {
        self.board = board
        self.kind = .task(task)
        self.decider = .pairedMac
        self.timeBox = ProposedWrite.defaultTimeBox
    }

    /// One change of an owner's administration on `board` (CC-41), made by `decider`: the person
    /// signed in, whose session the core sends it with, whatever the decider says.
    public init(board: BoardName, admin: AdminChange, decider: Decider) {
        self.board = board
        self.kind = .admin(admin)
        self.decider = decider
        self.timeBox = ProposedWrite.defaultTimeBox
    }

    /// A move of a task (CC-40): the paired Mac's, with the board's machine key, but for a
    /// reviewer's check and close, which go as `decider`, the person signed in, or wait for one.
    public init(board: BoardName, move: TaskMove, decider: Decider = .pairedMac) {
        self.board = board
        self.kind = .move(move)
        // CC-74: and a cancel the board takes only from a person.
        self.decider = move.step.isReviewers || move.context.asPerson ? decider : .pairedMac
        self.timeBox = ProposedWrite.defaultTimeBox
    }

    /// One of a plan's writes (CC-39): the paired Mac's, with the machine key, or a person's
    /// step, which ``WriteDesk`` gives the person signed in for the board as its decider.
    public init(board: BoardName, plan: PlanWrite, decider: Decider = .pairedMac) {
        self.board = board
        self.kind = .plan(plan)
        self.decider = decider
        self.timeBox = ProposedWrite.defaultTimeBox
    }

    /// A scoped task's session, started on this Mac through the gate (CC-60). The board decides
    /// nothing from the app: cycle asks it, as the person's own login, so no decider is recorded.
    public init(board: BoardName, session: SessionStartWrite) {
        self.board = board
        self.kind = .session(session)
        self.decider = .pairedMac
        self.timeBox = ProposedWrite.defaultTimeBox
    }

    /// The access request a decision is of; nil for a task's write, a move or a plan's write.
    public var request: Request? {
        guard case .decide(let request, _) = kind else { return nil }
        return request
    }

    /// The decision; nil for a task's write, a move or a plan's write.
    public var decision: BoardWrite.Decision? {
        guard case .decide(_, let decision) = kind else { return nil }
        return decision
    }

    /// The change of an owner's administration: nil for any other write (CC-41).
    public var admin: AdminChange? {
        guard case .admin(let admin) = kind else { return nil }
        return admin
    }

    /// The time box a person's approval starts with: the shortest.
    public static let defaultTimeBox = BoardWrite.TimeBox.oneHour

    /// Whether the write is a person's (CC-39): sent with the session of the person signed in
    /// at the board's service, never with the machine key. Its ``decider`` names them; while it
    /// names the paired Mac, nobody is signed in for the board, and nothing is sent. Since CC-74,
    /// the amendment of a started task's ask, and a cancel the board refused the machine key as a
    /// person's to make, are too.
    public var isPerson: Bool {
        switch kind {
        case .plan(let plan): plan.fields.isPerson
        case .task(let task): task.isPersons
        case .move(let move): move.context.asPerson
        // CC-75: a project write carries the person signed in from where it is proposed.
        case .decide, .admin, .session, .project: false
        }
    }

    /// What the core is asked to do: send the board a write, its action and its fields, or
    /// start a session on this Mac (CC-60). The action names the credential: the machine key, or
    /// the signed-in person's session.
    public var call: Call {
        switch kind {
        case .decide(let request, let decision):
            switch decider {
            case .pairedMac:
                return .boardWrite(.decide(board: board.description, request: request.id, decision: decision))
            case .person:
                return .boardWrite(
                    .decideAsPerson(
                        board: board.description, request: request.id, decision: decision,
                        timeBox: decision == .approved ? timeBox : .untilClose))
            }
        case .task(let task):
            return .boardWrite(task.params(board: board))
        case .move(let move):
            return .boardWrite(move.params(board: board))
        case .plan(let plan):
            return .boardWrite(.plan(board: board.description, plan.fields))
        case .admin(let admin):
            return .boardWrite(admin.params(board: board))
        case .session(let session):
            return .sessionStart(session.params)
        case .project(let project):
            return .accountWrite(project.params)
        }
    }

    /// What the core is asked to send to the board: the action and its fields, never a method
    /// or a path. Nil for a session's start, which is no write to the board (CC-60).
    public var params: BoardWrite.Params? {
        guard case .boardWrite(let params) = call else { return nil }
        return params
    }

    /// Whether the person chooses a time box: an approval made as a person.
    public var choosesTimeBox: Bool {
        decision == .approved && decider != .pairedMac
    }

    /// What the system's Touch ID prompt says CC is trying to do, after "CC is trying to".
    public var authenticationReason: String {
        switch kind {
        case .decide(let request, let decision):
            let verb = decision == .approved ? "approve" : "deny"
            guard let email = decider.email else { return "\(verb) access request \(request.id) on \(board)" }
            return "\(verb) access request \(request.id) on \(board) as \(email)"
        case .task(let task):
            // CC-74: the amendment, as the person signed in, whose session it goes with.
            let reason = task.authenticationReason(board: board)
            guard task.isPersons, let email = decider.email else { return reason }
            return "\(reason) as \(email)"
        case .move(let move):
            // CC-62: run as cycle, the command and where, on cycle's own login, not as the person signed in to CC.
            if let reason = move.cycleAuthenticationReason(board: board) { return reason }
            let reason = move.authenticationReason(board: board)
            guard let email = decider.email else { return reason }
            return "\(reason) as \(email)"
        case .plan(let plan):
            let reason = plan.authenticationReason(board: board)
            guard plan.fields.isPerson, let email = decider.email else { return reason }
            return "\(reason) as \(email)"
        case .admin(let admin):
            // CC-41: as the person signed in, whose session it goes with.
            let reason = admin.authenticationReason(board: board)
            guard let email = decider.email else { return reason }
            return "\(reason) as \(email)"
        case .session(let session):
            return session.authenticationReason(board: board)
        // CC-75: as the person signed in, whose session it goes with.
        case .project(let project):
            return project.authenticationReason(as: decider.email)
        }
    }

    /// Whether the sheet can ask for Touch ID: none of a decision's checks failed (CC-37); a
    /// move's fields say what it needs, and a reviewer's move goes only as the person signed in
    /// on this Mac, never with the machine key (CC-40), as a plan's person step does (CC-39).
    public var canConfirm: Bool {
        switch kind {
        case .decide: failedCheck == nil
        // CC-74: the amendment goes only as the person signed in for the board.
        case .task: !isPerson || decider != .pairedMac
        // CC-62: not while the core looks for the task's worktree; and run as cycle, a reviewer's
        // close goes on cycle's own login, so it waits for nobody to sign in to CC. CC-74: a cancel
        // the board takes only from a person goes only as one.
        case .move(let move):
            move.isComplete && move.isSettled && (!move.step.isReviewers || decider != .pairedMac || move.runsCycle)
                && (!move.context.asPerson || decider != .pairedMac)
        // CC-39: a person's step goes only as the person signed in for the board.
        case .plan(let plan): !plan.fields.isPerson || decider != .pairedMac
        // CC-41: a change goes only as the person signed in, whose session it goes with.
        case .admin: decider != .pairedMac
        // CC-60: the sheet names everything a start needs before it is offered.
        case .session: true
        // CC-75: a project or a repository goes only as the person signed in.
        case .project: decider != .pairedMac
        }
    }

    /// The owner and placeholder checks of a decision made as a person, as the board makes
    /// them (pow/commitcycle apps/api/src/routes/access.ts:110-157), from what the page read
    /// of the zone and the person's sign-in. None for the paired Mac's: the board answers it.
    public var checks: [DecisionCheck] {
        guard case .person(let email, let ownsOrganization) = decider, case .decide(let request, _) = kind else { return [] }
        let zone = request.zoneName.map { "\($0) (\(request.zoneId))" } ?? request.zoneId
        guard let owner = request.zoneOwner?.trimmingCharacters(in: .whitespacesAndNewlines), !owner.isEmpty else {
            return [
                DecisionCheck(
                    kind: .owner, result: .unknown,
                    text: "CC has not read who owns \(zone): \(board) checks it as it decides, and refuses it if you are not the owner.")
            ]
        }
        if DecisionCheck.isPlaceholder(owner) {
            let org = board.tenant
            return [
                DecisionCheck(
                    kind: .owner, result: .passed, text: "\(zone) has no owner yet: \(owner) is cycle init's placeholder."),
                ownsOrganization
                    ? DecisionCheck(
                        kind: .placeholder, result: .passed,
                        text: "An owner of \(org) answers its requests, and you are one.")
                    : DecisionCheck(
                        kind: .placeholder, result: .failed,
                        text:
                            "An owner of \(org) answers its requests, and you are not one, as of your sign-in. Ask an owner of \(org) to decide it, or sign in again if that changed."),
            ]
        }
        if owner.lowercased() == email.lowercased() {
            return [DecisionCheck(kind: .owner, result: .passed, text: "You own \(zone).")]
        }
        return [
            DecisionCheck(
                kind: .owner, result: .failed,
                text: "\(owner) owns \(zone), and you are signed in as \(email): \(board) takes this decision only from the zone's owner.")
        ]
    }

    /// The first check that failed: while there is one, nothing can be sent.
    public var failedCheck: DecisionCheck? {
        checks.first { $0.result == .failed }
    }
}

/// One check of a decision made as a person, before anything is sent (CC-37).
public struct DecisionCheck: Hashable, Sendable {
    public enum Kind: Sendable, Hashable {
        /// The zone's owner is the person signed in.
        case owner
        /// The zone's owner is a placeholder, and the person owns the organization.
        case placeholder
    }

    public enum Result: Sendable, Hashable {
        case passed, failed
        /// CC has not read what it needs: the board checks it.
        case unknown
    }

    public let kind: Kind
    public let result: Result
    public let text: String

    public init(kind: Kind, result: Result, text: String) {
        self.kind = kind
        self.result = result
        self.text = text
    }

    /// `cycle init`'s placeholder owner, as the board tells it (escalation.ts isPlaceholderOwner):
    /// an address at todo@.
    public static func isPlaceholder(_ owner: String) -> Bool {
        owner.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("todo@")
    }
}

/// How the person's Touch ID, or the Mac's password, went.
public enum WriteAuthentication: Sendable, Equatable {
    case passed
    /// The person cancelled it, or the system did.
    case cancelled
    /// It did not pass, in the system's words.
    case failed(String)
}

/// Asks the person for Touch ID or the Mac's password: LocalAuthentication on the Mac, a
/// stand-in in the tests on Linux.
public protocol WriteAuthenticating: Sendable {
    /// Asks once, saying `reason`: what CC is trying to do.
    func authenticate(reason: String) async -> WriteAuthentication
}

/// A write the person confirmed, behind Touch ID or the Mac's password. Only
/// ``WriteConfirmation`` makes one, and only after the authentication passed: the core's
/// write takes nothing else.
public struct ConfirmedWrite: Sendable, Equatable {
    public let write: ProposedWrite

    /// Made in this file only.
    fileprivate init(_ write: ProposedWrite) {
        self.write = write
    }

    /// What the core is asked to do: send the board's write, or start a session (CC-60).
    public var call: ProposedWrite.Call { write.call }

    /// What the core is asked to send to the board: nil for a session's start (CC-60).
    public var params: BoardWrite.Params? { write.params }

    /// CC-62: what the core is asked to run as cycle, when the write is a close or a send-back,
    /// or since CC-83 a hand-in, that goes in the task's own worktree; nil when it goes to the board.
    public var cycle: CycleRun.Params? { write.cycleRun }
}

/// How a write ended, as the app shows it.
public enum WriteOutcome: Sendable, Equatable {
    /// The board did it. `recordedBy`: the name it recorded, when it said one. `made`: what a
    /// task's write made (CC-38), what a move's answer says (CC-40), or what a plan's write made or
    /// changed (CC-39).
    case done(recordedBy: String?, made: WriteMade? = nil)
    /// The board refused it, with its HTTP status and its own words, whole. `failures`: its
    /// words field by field, when it gave them so (CC-38): the closing gate's for a close (CC-40).
    case refused(http: Int, message: String, failures: [BoardWrite.Failure] = [])
    /// The board made the change of an owner's administration (CC-41). `note`: what it said
    /// beside it, such as that an address was a member already.
    case changed(note: String?)
    /// The board made the credential (CC-41): shown once, in the sheet, and nowhere else.
    case made(MadeCredential)
    /// No usable answer, in the core's words or the app's. `sent`: whether it left the Mac,
    /// so that the board may have done it.
    case failed(message: String, sent: Bool)
    /// CC-62: a close or a send-back, or since CC-83 a hand-in, ran as cycle in the task's own
    /// worktree, and ended so, with what cycle printed.
    case ran(CycleRan)
}

/// Sends a confirmed write to the core: CCPairing's CoreWriter in the app, a recorder in the
/// tests. Nothing but a ``ConfirmedWrite`` goes in.
public protocol WriteSending: Sendable {
    func send(_ write: ConfirmedWrite) async -> WriteOutcome
}

/// Where a confirmation is.
public enum WriteConfirmationState: Sendable, Equatable {
    /// The sheet shows the write, and waits for the person. `note`: why the last Touch ID
    /// sent nothing, when one did not pass.
    case ready(note: String?)
    /// Touch ID, or the Mac's password, is asked.
    case authenticating
    /// The write is on its way: it cannot be called back.
    case sending
    /// The board did it. `made`: what a task's write made (CC-38), what a move's answer says
    /// (CC-40), or what a plan's write made or changed (CC-39).
    case done(recordedBy: String?, made: WriteMade? = nil)
    /// The board refused it, in its own words.
    case refused(http: Int, message: String)
    /// No usable answer.
    case failed(message: String, sent: Bool)
    /// The sheet closed without sending anything.
    case cancelled
    /// A person's write, and nobody is signed in on this Mac (CC-39): the sheet says to sign in,
    /// and sends nothing.
    case signIn
    // CC-41
    /// The board made the change of an owner's administration.
    case changed(note: String?)
    /// The board made the credential, which the sheet shows once. `copied`: the person
    /// pressed Copy.
    case made(MadeCredential, copied: Bool)
    // CC-62
    /// A close, a send-back or a hand-in (CC-83) ran as cycle in the task's own worktree, and ended so.
    case ran(CycleRan)

    /// Whether the sheet's work is over: closed, or a write ended.
    public var isOver: Bool {
        switch self {
        case .ready, .authenticating, .sending, .signIn: false
        case .done, .refused, .failed, .cancelled, .changed, .made, .ran: true
        }
    }
}

/// What the sheet draws and what its buttons do: the app's ``WriteConfirmation``, or a
/// catalog fixture held in one state.
@MainActor
public protocol WriteConfirmationViewModel: AnyObject {
    var screen: WriteSheet { get }
    /// The sheet's confirm button: Touch ID, then the write.
    func confirm()
    /// Cancel, or Escape: nothing is sent. Once the write ended, it closes the sheet.
    func cancel()
    /// The time box of an approval made as a person (CC-37), while the sheet waits for the person.
    func choose(_ timeBox: BoardWrite.TimeBox)
    /// Called after every change of the screen: the view's, to draw it again.
    var onChange: (@MainActor () -> Void)? { get set }
    /// What the person typed into one of the sheet's fields (CC-40).
    func edit(_ field: TaskMove.Field, _ text: String)
    /// Copy, beside a credential the board made: onto the pasteboard, once more (CC-41).
    func copyMade()
    /// The place a write that ended opens, as the sheet's ``WriteSheet/opens`` offers it: a
    /// session started, which the sheet closes onto (CC-60).
    func openPlace()
    /// CC-65: what a session's start runs, Claude Code or Codex, while the sheet waits for the
    /// person and the app names both.
    func choose(engine: SessionsView.Engine)
    /// CC-75: the next step a sheet whose write ended offers, as ``WriteSheet/offer`` says it:
    /// the sheet closes, and the step goes to the desk.
    func takeOffer()
}

extension WriteConfirmationViewModel {
    /// A sheet that offers no place opens none.
    public func openPlace() {}
}

extension WriteConfirmationViewModel {
    /// A sheet held in one state, as a catalog fixture is, takes nothing typed.
    public func edit(_ field: TaskMove.Field, _ text: String) {}
}

extension WriteConfirmationViewModel {
    /// A sheet that shows no credential has nothing to copy.
    public func copyMade() {}
}

extension WriteConfirmationViewModel {
    /// A sheet that offers no time box does nothing with one.
    public func choose(_ timeBox: BoardWrite.TimeBox) {}
}

extension WriteConfirmationViewModel {
    /// A sheet that offers no engine does nothing with one (CC-65).
    public func choose(engine: SessionsView.Engine) {}
}

extension WriteConfirmationViewModel {
    /// A sheet that offers no next step takes none (CC-75).
    public func takeOffer() {}
}

/// One confirmation: one write proposed, shown, confirmed behind Touch ID or the Mac's
/// password, and sent once; or cancelled, and nothing sent.
@MainActor
public final class WriteConfirmation: WriteConfirmationViewModel {
    /// The write, with the time box the person chose (CC-37), and what the person typed into a
    /// move's fields since (CC-40).
    public private(set) var write: ProposedWrite {
        didSet {
            guard write != oldValue else { return }
            onChange?()
        }
    }
    public private(set) var state: WriteConfirmationState = .ready(note: nil) {
        didSet {
            guard state != oldValue else { return }
            onChange?()
        }
    }
    public var onChange: (@MainActor () -> Void)?
    /// Called once the write ended, with how: the Studio's, so that the page says it at once.
    public var onOutcome: (@MainActor (WriteOutcome) -> Void)?
    /// Called once, as the sheet closes: with the write's outcome, or nil when nothing was sent.
    public var onClose: (@MainActor (WriteOutcome?) -> Void)?
    /// Called with the place the sheet's Open… opens, just before it closes (CC-60): the
    /// Studio's, which shows it.
    public var onOpenPlace: (@MainActor (Place) -> Void)?
    /// CC-75: called with the next step the sheet offered, just after it closed: the desk's,
    /// which proposes the next write or opens the pairing.
    public var onOffer: (@MainActor (WriteSheetOffer.Action) -> Void)?

    /// The name the board will record, when the app knows it.
    public let recorder: String?
    /// Where Copy puts a credential the board made (CC-41): the Mac's pasteboard in the app.
    public var pasteboard: (any Pasteboard)?
    /// CC-74: the person signed in for the write's board, as it stands when the board says a write
    /// is a person's to make: the Studio's, through the desk. Nobody, the paired Mac, by default.
    public var person: @MainActor () -> ProposedWrite.Decider = { .pairedMac }
    private let authenticator: any WriteAuthenticating
    private let sender: any WriteSending
    private var outcome: WriteOutcome?
    private var closed = false

    /// A person's write (CC-39) whose decider is the paired Mac, nobody being signed in for its
    /// board, waits on the sheet saying so, and nothing is sent.
    public init(_ write: ProposedWrite, recorder: String?, authenticator: any WriteAuthenticating, sender: any WriteSending) {
        self.write = write
        self.recorder = recorder
        self.authenticator = authenticator
        self.sender = sender
        if write.isPerson && write.decider == .pairedMac { state = .signIn }
    }

    public var screen: WriteSheet {
        WriteSheetPresenter.sheet(write, recorder: recorder, state: state)
    }

    /// The time box of an approval made as a person, while the sheet waits for the person
    /// (CC-37). Nothing else changes a write once it is proposed, but what a move's fields say
    /// (CC-40) and what a session's start runs (CC-65).
    public func choose(_ timeBox: BoardWrite.TimeBox) {
        guard case .ready = state, write.choosesTimeBox else { return }
        write.timeBox = timeBox
    }

    /// What a session's start runs, while the sheet waits for the person (CC-65): the claude or
    /// the codex the app names, when it names both, and no other program.
    public func choose(engine: SessionsView.Engine) {
        guard case .ready = state, case .session(let session) = write.kind, let running = session.running(engine) else { return }
        write.kind = .session(running)
    }

    /// Asks for Touch ID or the Mac's password, and sends the write once it passed. Does
    /// nothing unless the sheet waits for the person: a second press sends nothing more, and
    /// a decision made as a person whose owner or placeholder check failed sends nothing (CC-37).
    public func confirm() {
        guard case .ready = state, write.canConfirm else { return }
        state = .authenticating
        let authenticator = authenticator
        let reason = write.authenticationReason
        Task { [weak self] in
            let answer = await authenticator.authenticate(reason: reason)
            await self?.authenticated(answer)
        }
    }

    private func authenticated(_ answer: WriteAuthentication) async {
        // Cancelled while Touch ID was asked: nothing is sent, whatever it answered.
        guard state == .authenticating else { return }
        switch answer {
        case .cancelled:
            state = .ready(note: "Touch ID was cancelled, so nothing was sent.")
        case .failed(let reason):
            state = .ready(note: "Touch ID or the password did not pass, so nothing was sent. \(reason)")
        case .passed:
            state = .sending
            // The write as the sheet showed it when the person confirmed: its time box too.
            let outcome = await sender.send(ConfirmedWrite(write))
            self.outcome = outcome
            switch outcome {
            case .done(let recordedBy, let made):
                // CC-60: git's fetch of origin's main failed, and nothing was made. The sheet waits
                // again with git's words, offering the origin/main the checkout already has:
                // nothing starts unless the person confirms that too, behind Touch ID again.
                if case .session(var session) = write.kind, session.params.kind == .start,
                    let failure = SessionStartWrite.FetchFailure(made?.session)
                {
                    session.fetchFailure = failure
                    session.params.kind = .fromHeldMain
                    write.kind = .session(session)
                    state = .ready(note: nil)
                } else {
                    state = .done(recordedBy: recordedBy, made: made)
                }
            case .refused(let http, let message, let failures):
                // CC-40: the closing gate refused a close because files avoided the hook, which is
                // what an override is for: the sheet waits again, with the board's words and the
                // override's field. Nothing goes unless the person confirms it, behind Touch ID again.
                if case .move(var move) = write.kind, move.step == .close, !move.context.asksForOverride,
                    failures.contains(where: { $0.field == "events" })
                {
                    move.context.asksForOverride = true
                    move.context.refusal = message
                    write.kind = .move(move)
                    state = .ready(note: nil)
                } else if case .move(var move) = write.kind, move.step == .cancel, !move.context.asPerson, http == 403,
                    failures.contains(where: { $0.field == "plan" })
                {
                    // CC-74: the board takes this cancel only from a person, and changed nothing: it
                    // checks before the move. The sheet waits again with its words, as the person
                    // signed in for the board, or saying to sign in. The cancel goes again only if
                    // the person confirms it, behind Touch ID again, as the person's own write: the
                    // board sees one cancel for each confirmation, and nothing is sent twice.
                    move.context.asPerson = true
                    move.context.refusal = message
                    write.kind = .move(move)
                    write.decider = person()
                    state = write.decider == .pairedMac ? .signIn : .ready(note: nil)
                } else {
                    state = .refused(http: http, message: message)
                }
            case .failed(let message, let sent): state = .failed(message: message, sent: sent)
            case .changed(let note): state = .changed(note: note)
            case .made(let made): state = .made(made, copied: false)
            // CC-62: cycle's end, with its words.
            case .ran(let ran): state = .ran(ran)
            }
            onOutcome?(outcome)
        }
    }

    /// Cancel or Escape before the write goes: nothing is sent, and the sheet closes. While
    /// the write is on its way, nothing: it cannot be called back. Once it ended, the sheet
    /// closes.
    public func cancel() {
        switch state {
        case .ready, .authenticating, .signIn:
            state = .cancelled
            close()
        case .sending:
            return
        case .done, .refused, .failed, .cancelled, .changed, .ran:
            close()
        case .made:
            // What the board made goes with the sheet: nothing keeps it.
            state = .cancelled
            outcome = nil
            close()
        }
    }

    /// Copy, beside a credential the board made: onto the pasteboard, as a secret (CC-41). What
    /// the sheet shows goes, which for a connector made for a client (CC-82) is the command or the
    /// settings with its URL in them.
    public func copyMade() {
        guard case .made(let made, _) = state, let pasteboard else { return }
        pasteboard.copySecret(screen.made?.value ?? made.value)
        state = .made(made, copied: true)
    }

    private func close() {
        guard !closed else { return }
        closed = true
        onClose?(outcome)
    }

    /// The place the sheet offers once a write ended (CC-60): the session a start started. It
    /// closes the sheet, as Close does, and the Studio opens the place.
    public func openPlace() {
        guard state.isOver, state != .cancelled, let place = screen.opens?.place else { return }
        onOpenPlace?(place)
        cancel()
    }

    /// CC-75: the next step the sheet offers once a write ended: a repository added to the
    /// project made, or the pairing of the board made. The sheet closes first, as Close does, so
    /// that the desk is free for the next write, which its own sheet confirms behind Touch ID.
    /// Taken once: a sheet that closed offers nothing more.
    public func takeOffer() {
        guard !closed, state.isOver, state != .cancelled, let offer = screen.offer else { return }
        cancel()
        onOffer?(offer.action)
    }

    /// What the person typed into one of a move's fields, while the sheet waits for them: it
    /// goes into the write that Touch ID confirms, and nowhere else (CC-40).
    public func edit(_ field: TaskMove.Field, _ text: String) {
        guard case .ready = state, case .move(var move) = write.kind, move.text(of: field) != text else { return }
        move.set(field, text)
        // The write's didSet draws the sheet again.
        write.kind = .move(move)
    }

    /// CC-62: the way the core's look settles a close, a send-back or a hand-in on, while the
    /// sheet waits for the person and the way is not settled yet. Nothing else changes the way.
    public func found(_ way: TaskMove.Way) {
        guard case .ready = state, case .move(var move) = write.kind, !move.isSettled else { return }
        move.way = way
        write.kind = .move(move)
    }
}

/// The Studio's one desk for decisions: it holds at most one confirmation at a time, makes it
/// with the app's authenticator and sender, and tells the Studio how each ended. A proposal
/// while one is open is dropped: one request at a time, never a batch.
@MainActor
public final class WriteDesk {
    public private(set) var current: WriteConfirmation?
    /// Called with each confirmation it opens: the app's, to show its sheet.
    public var onOpen: (@MainActor (WriteConfirmation) -> Void)?
    /// Called as each closes, Cancel, Escape or Close, once: the app's, to take its sheet down.
    public var onClose: (@MainActor (WriteConfirmation) -> Void)?
    /// CC-75: called with a board a sheet offered to pair this Mac with, once the person chose
    /// it: the app's, which opens Pair a board with it typed in. Nothing pairs on its own.
    public var onPair: (@MainActor (BoardName) -> Void)?

    /// Whether the person signed in on this Mac (CC-37) belongs to `board`'s organization, so
    /// that a plan's person step goes with their session (CC-39), as an amendment of the ask and a
    /// cancel the board takes only from a person do (CC-74).
    public func signedIn(_ board: BoardName) -> Bool {
        PagePresenter.decider(board, signedIn: studio?.state.signedIn) != .pairedMac
    }

    private let authenticator: any WriteAuthenticating
    private let sender: any WriteSending
    private weak var studio: StudioModel?
    /// Where a sheet's Copy puts a credential the board made (CC-41): the Mac's pasteboard in the app.
    public var pasteboard: (any Pasteboard)?
    /// CC-62: asks the core for a task's worktree, so that a close or a send-back, and since CC-83
    /// a hand-in, goes as cycle there. Without one, as a desk made for CC-40's tests is, they go
    /// to the board as before.
    private let finder: (any WorktreeFinding)?

    public init(
        authenticator: any WriteAuthenticating, sender: any WriteSending, studio: StudioModel?, finder: (any WorktreeFinding)? = nil
    ) {
        self.authenticator = authenticator
        self.sender = sender
        self.studio = studio
        self.finder = finder
    }

    /// Opens a confirmation of `write`; nil, and nothing opened, while another is open.
    /// `closed`: called once as the sheet closes, with the write's outcome, or nil when
    /// nothing was sent (CC-38, CC-39: the form that proposed it, which stays open until then).
    @discardableResult
    public func propose(_ write: ProposedWrite, closed: (@MainActor (WriteOutcome?) -> Void)? = nil) -> WriteConfirmation? {
        guard current == nil else { return nil }
        // A plan's person step goes as the person signed in for the board (CC-37, CC-39), whom
        // the sheet names; with nobody, it says to sign in and sends nothing.
        var proposed = write
        if proposed.isPerson { proposed.decider = PagePresenter.decider(write.board, signedIn: studio?.state.signedIn) }
        // CC-62: a close or a send-back goes as cycle in the task's own worktree when this Mac can;
        // CC-83: a hand-in too.
        var looking: CyclePlace?
        if finder != nil, case .move(var move) = proposed.kind,
            let way = TaskMove.way(for: move, board: write.board, mac: studio?.state.mac ?? MacSetup())
        {
            move.way = way
            proposed.kind = .move(move)
            if case .looking(let place) = way { looking = place }
        }
        // A person's decision is recorded in their name (CC-37); the paired Mac's in its pairer's.
        let recorder = proposed.decider.email ?? studio?.state.decisions[write.board]?.recordedBy
        let confirmation = WriteConfirmation(proposed, recorder: recorder, authenticator: authenticator, sender: sender)
        confirmation.pasteboard = pasteboard  // CC-41: a credential the board made, copied once
        // CC-74: who a write goes as once the board says it is a person's: whoever is signed in then.
        let board = write.board
        confirmation.person = { [weak self] in PagePresenter.decider(board, signedIn: self?.studio?.state.signedIn) }
        confirmation.onOpenPlace = { [weak self] place in self?.studio?.open(place) }  // CC-60: the session started
        confirmation.onOffer = { [weak self] action in self?.take(action) }  // CC-75: the next step, chosen
        confirmation.onOutcome = { [weak self, weak confirmation, proposed] outcome in
            self?.studio?.wrote(confirmation?.write ?? proposed, outcome)
        }
        confirmation.onClose = { [weak self, weak confirmation] outcome in
            guard let self, let confirmation, self.current === confirmation else { return }
            self.current = nil
            self.onClose?(confirmation)
            closed?(outcome)
        }
        current = confirmation
        onOpen?(confirmation)
        // CC-62: the core looks for the worktree while the sheet shows the move; its answer
        // settles the way, unless the sheet closed meanwhile.
        if let finder, let place = looking {
            let board = write.board
            Task { [weak confirmation] in
                let answer = await finder.find(board: board, place: place)
                confirmation?.found(TaskMove.Way.found(answer, in: place))
            }
        }
        return confirmation
    }

    /// CC-75: the next step a sheet offered, which the person chose: the next write, proposed
    /// as any is, or the pairing of a board, which the app opens.
    private func take(_ action: WriteSheetOffer.Action) {
        switch action {
        case .propose(let write): propose(write)
        case .pair(let board): onPair?(board)
        }
    }
}
