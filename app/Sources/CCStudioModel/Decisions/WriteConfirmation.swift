import CCBoardView
import Foundation

// The one place a decision made in the app goes through (CC-29). A press of Approve or Deny
// proposes one write; the sheet shows what it is, where it goes and the name the board will
// record; Touch ID or the Mac's password confirms it; and only then is it sent, once. Cancel,
// Escape, a cancelled or failed Touch ID send nothing. One at a time: there is no bulk, no
// "always", no queue and no retry.
//
// Nothing else in the app can send a write. The core's write takes a ``ConfirmedWrite``,
// through ``WriteSending``, and only this file makes one, and only after the person's
// authentication passed. A test reads every source file of the app to hold it so.

/// A write a person proposed from a page, before anything is sent: approve or deny one
/// access request on one board; or, since CC-38, one of a task's writes before the gate, or
/// an access request (``TaskWrite``); or, since CC-39, one of a plan's writes (``PlanWrite``).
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

        public init(
            id: String, taskId: String, taskTitle: String? = nil, zoneId: String, zoneName: String? = nil, mode: BoardView.Mode,
            reason: String, alternative: String = "", requestedBy: String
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
        }

        /// The request as a page row read it.
        public init(_ request: PageView.Request) {
            self.init(
                id: request.id, taskId: request.taskId, taskTitle: request.taskTitle, zoneId: request.zoneId,
                zoneName: request.zoneName, mode: request.mode, reason: request.reason, alternative: request.alternative,
                requestedBy: request.requestedBy)
        }
    }

    /// What the write is.
    public enum Kind: Hashable, Sendable {
        /// Approve or deny an access request (CC-29).
        case decide(Request, BoardWrite.Decision)
        /// A task's write before the gate, or an access request (CC-38).
        case task(TaskWrite)
        /// One of a plan's writes (CC-39).
        case plan(PlanWrite)
    }

    public var board: BoardName
    public var kind: Kind

    public init(board: BoardName, request: Request, decision: BoardWrite.Decision) {
        self.board = board
        self.kind = .decide(request, decision)
    }

    /// A task's write before the gate, or an access request (CC-38).
    public init(board: BoardName, task: TaskWrite) {
        self.board = board
        self.kind = .task(task)
    }

    /// One of a plan's writes (CC-39).
    public init(board: BoardName, plan: PlanWrite) {
        self.board = board
        self.kind = .plan(plan)
    }

    /// The access request a decision is of; nil for a task's write or a plan's.
    public var request: Request? {
        guard case .decide(let request, _) = kind else { return nil }
        return request
    }

    /// The decision; nil for a task's write or a plan's.
    public var decision: BoardWrite.Decision? {
        guard case .decide(_, let decision) = kind else { return nil }
        return decision
    }

    /// Whether the write is a person's (CC-39): sent with the session of the person signed in
    /// on this Mac, never with the machine key.
    public var isPerson: Bool {
        guard case .plan(let plan) = kind else { return false }
        return plan.fields.isPerson
    }

    /// What the core is asked to send: the action and its fields, never a method or a path.
    public var params: BoardWrite.Params {
        switch kind {
        case .decide(let request, let decision): .decide(board: board.description, request: request.id, decision: decision)
        case .task(let task): task.params(board: board)
        case .plan(let plan): .plan(board: board.description, plan.fields)
        }
    }

    /// What the system's Touch ID prompt says CC is trying to do, after "CC is trying to".
    public var authenticationReason: String {
        switch kind {
        case .decide(let request, let decision): "\(decision == .approved ? "approve" : "deny") access request \(request.id) on \(board)"
        case .task(let task): task.authenticationReason(board: board)
        case .plan(let plan): plan.authenticationReason(board: board)
        }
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

    /// What the core is asked to send.
    public var params: BoardWrite.Params { write.params }
}

/// How a write ended, as the app shows it.
public enum WriteOutcome: Sendable, Equatable {
    /// The board did it. `recordedBy`: the name it recorded, when it said one. `made`: what a
    /// task's write made (CC-38), or what a plan's write made or changed (CC-39).
    case done(recordedBy: String?, made: WriteMade? = nil)
    /// The board refused it, with its HTTP status and its own words, whole. `failures`: its
    /// words field by field, when it gave them so (CC-38).
    case refused(http: Int, message: String, failures: [BoardWrite.Failure] = [])
    /// No usable answer, in the core's words or the app's. `sent`: whether it left the Mac,
    /// so that the board may have done it.
    case failed(message: String, sent: Bool)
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
    /// The board did it. `made`: what a task's write made (CC-38), or what a plan's write made
    /// or changed (CC-39).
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

    /// Whether the sheet's work is over: closed, or a write ended.
    public var isOver: Bool {
        switch self {
        case .ready, .authenticating, .sending, .signIn: false
        case .done, .refused, .failed, .cancelled: true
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
    /// Called after every change of the screen: the view's, to draw it again.
    var onChange: (@MainActor () -> Void)? { get set }
}

/// One confirmation: one write proposed, shown, confirmed behind Touch ID or the Mac's
/// password, and sent once; or cancelled, and nothing sent.
@MainActor
public final class WriteConfirmation: WriteConfirmationViewModel {
    public let write: ProposedWrite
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

    /// The name the board will record, when the app knows it.
    public let recorder: String?
    private let authenticator: any WriteAuthenticating
    private let sender: any WriteSending
    private var outcome: WriteOutcome?
    private var closed = false

    /// `signedIn`: whether a person is signed in on this Mac, whose session a person's write
    /// carries (CC-39). Without one, a person's write waits on the sheet saying so, and nothing
    /// is sent.
    public init(
        _ write: ProposedWrite, recorder: String?, authenticator: any WriteAuthenticating, sender: any WriteSending,
        signedIn: Bool = false
    ) {
        self.write = write
        self.recorder = recorder
        self.authenticator = authenticator
        self.sender = sender
        if write.isPerson && !signedIn { state = .signIn }
    }

    public var screen: WriteSheet {
        WriteSheetPresenter.sheet(write, recorder: recorder, state: state)
    }

    /// Asks for Touch ID or the Mac's password, and sends the write once it passed. Does
    /// nothing unless the sheet waits for the person: a second press sends nothing more.
    public func confirm() {
        guard case .ready = state else { return }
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
            let outcome = await sender.send(ConfirmedWrite(write))
            self.outcome = outcome
            switch outcome {
            case .done(let recordedBy, let made): state = .done(recordedBy: recordedBy, made: made)
            case .refused(let http, let message, _): state = .refused(http: http, message: message)
            case .failed(let message, let sent): state = .failed(message: message, sent: sent)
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
        case .done, .refused, .failed, .cancelled:
            close()
        }
    }

    private func close() {
        guard !closed else { return }
        closed = true
        onClose?(outcome)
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

    /// Whether a person is signed in on this Mac for `board`, whose session a person's write
    /// carries (CC-39). Nobody is until CC-37's sign-in says so.
    public var signedIn: @MainActor (BoardName) -> Bool = { _ in false }

    private let authenticator: any WriteAuthenticating
    private let sender: any WriteSending
    private weak var studio: StudioModel?

    public init(authenticator: any WriteAuthenticating, sender: any WriteSending, studio: StudioModel?) {
        self.authenticator = authenticator
        self.sender = sender
        self.studio = studio
    }

    /// Opens a confirmation of `write`; nil, and nothing opened, while another is open.
    /// `closed`: called once as the sheet closes, with the write's outcome, or nil when
    /// nothing was sent (CC-38, CC-39: the form that proposed it, which stays open until then).
    @discardableResult
    public func propose(_ write: ProposedWrite, closed: (@MainActor (WriteOutcome?) -> Void)? = nil) -> WriteConfirmation? {
        guard current == nil else { return nil }
        let confirmation = WriteConfirmation(
            write, recorder: studio?.state.decisions[write.board]?.recordedBy, authenticator: authenticator, sender: sender,
            signedIn: signedIn(write.board))
        confirmation.onOutcome = { [weak self] outcome in
            self?.studio?.wrote(write, outcome)
        }
        confirmation.onClose = { [weak self, weak confirmation] outcome in
            guard let self, let confirmation, self.current === confirmation else { return }
            self.current = nil
            self.onClose?(confirmation)
            closed?(outcome)
        }
        current = confirmation
        onOpen?(confirmation)
        return confirmation
    }
}
