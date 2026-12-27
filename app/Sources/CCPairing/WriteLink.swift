import CCBoardView
import CCCoreLink
import CCStudioModel
import Foundation

/// The confirmation's link to the core (CC-29): the one place in the app that calls the
/// core's `board.write`, and only with a ``ConfirmedWrite``, which only the confirmation
/// makes, once the person's Touch ID or the Mac's password passed. A test reads every
/// source file of the app to hold it so. Since CC-60 it is also the one place that calls the
/// core's `session.start`, the same way.
public struct CoreWriter: WriteSending {
    private let core: (any CoreCalling)?

    /// A writer through `core`, the supervisor, or nothing when the build has no core.
    public init(core: (any CoreCalling)?) {
        self.core = core
    }

    public func send(_ write: ConfirmedWrite) async -> WriteOutcome {
        guard let core else { return .failed(message: "CC's core is not running, so nothing was sent.", sent: false) }
        switch write.call {
        case .boardWrite(let params):
            do {
                return Self.outcome(try await core.sendWrite(params))
            } catch {
                return Self.outcome(of: error)
            }
        case .sessionStart(let start):
            // CC-60: the core starts it on this Mac, and answers how it ended.
            do {
                return Self.started(try await core.startSession(start))
            } catch {
                return Self.startOutcome(of: error)
            }
        }
    }

    // MARK: - A session's start (CC-60)

    /// What the core's answer to a start means: whatever it says, the core answered, and the
    /// sheet words it from the answer.
    static func started(_ answer: SessionStart.Result) -> WriteOutcome {
        var made = WriteMade()
        made.session = answer
        return .done(recordedBy: nil, made: made)
    }

    /// What an error a start's call met means: whether the core may have started it.
    static func startOutcome(of error: any Error) -> WriteOutcome {
        let mayHave = "The session may have started: Agent sessions shows it if it did."
        switch error {
        case CoreProcess.Failure.refused(let refusal):
            switch refusal.code {
            case .timeout, .internal:
                return .failed(message: "\(refusal.message) \(mayHave)", sent: true)
            default:
                // The core refused the request before it ran anything: params it does not take.
                return .failed(message: refusal.message, sent: false)
            }
        case CoreProcess.Failure.notStarted, CoreSupervisor.Failure.notStarted, CoreSupervisor.Failure.notReady:
            return .failed(message: "\(CoreTrouble.describe(error)) Nothing ran.", sent: false)
        default:
            // The core went away, or did not answer, while it held the start.
            return .failed(message: "\(CoreTrouble.describe(error)) \(mayHave)", sent: true)
        }
    }

    /// What the core's answer means. Done, a decision names who the board recorded; a change
    /// of an owner's administration, what the board said beside it; and a credential made,
    /// the credential, which only the sheet shows (CC-41).
    static func outcome(_ answer: BoardWrite.Answer) -> WriteOutcome {
        switch answer.status {
        case .done where answer.action.isMint:
            switch (answer.action, answer.ticket, answer.url) {
            case (.pairInvite, let ticket?, _):
                return .made(MadeCredential(kind: .ticket, value: ticket, expiresAt: answer.expiresAt))
            case (.pairConnector, _, let url?):
                return .made(MadeCredential(kind: .connector, value: url))
            default:
                return .failed(message: "\(answer.board) answered without what it made, so there is nothing to show.", sent: true)
            }
        case .done where answer.action.isAdmin:
            return .changed(note: answer.note)
        case .done:
            // CC-38: what a task's write made, when its answer says it; CC-40: what a move moved,
            // the branch its grant binds and when the grant ends; CC-39: what a plan's write made
            // or changed.
            let made = WriteMade(
                task: answer.task, item: answer.item, request: answer.request, draft: answer.draft, branch: answer.branch,
                expires: answer.expires, noteKept: answer.noteKept, plan: answer.plan, rev: answer.rev, proposal: answer.proposal,
                failed: answer.failed ?? [])
            return .done(recordedBy: answer.recordedBy, made: made.isEmpty ? nil : made)
        case .refused:
            return .refused(
                http: answer.http ?? 400, message: answer.message ?? "\(answer.board) refused it.", failures: answer.failures ?? [])
        case .failed:
            return .failed(message: answer.message ?? "The core could not send it.", sent: answer.sent ?? true)
        }
    }

    /// What an error the call met means: whether the write may have left the Mac.
    static func outcome(of error: any Error) -> WriteOutcome {
        let mayHave = "The board may have done it: the page shows it after the next read."
        switch error {
        case CoreProcess.Failure.refused(let refusal):
            switch refusal.code {
            case .timeout, .internal:
                return .failed(message: "\(refusal.message) \(mayHave)", sent: true)
            default:
                // The core refused the request before it sent anything: over budget, a board it
                // holds no key for, params it does not take.
                return .failed(message: refusal.message, sent: false)
            }
        case CoreProcess.Failure.notStarted, CoreSupervisor.Failure.notStarted, CoreSupervisor.Failure.notReady:
            return .failed(message: "\(CoreTrouble.describe(error)) Nothing was sent.", sent: false)
        default:
            // The core went away, or did not answer, while it held the write.
            return .failed(message: "\(CoreTrouble.describe(error)) \(mayHave)", sent: true)
        }
    }
}

/// The Studio's desk for decisions, as the app makes it and the tests make it too: its
/// confirmations ask `authenticator`, Touch ID on the Mac, and send through the core.
@MainActor
public enum WriteLink {
    public static func desk(
        core: (any CoreCalling)?, studio: StudioModel, authenticator: any WriteAuthenticating
    ) -> WriteDesk {
        WriteDesk(authenticator: authenticator, sender: CoreWriter(core: core), studio: studio)
    }
}
