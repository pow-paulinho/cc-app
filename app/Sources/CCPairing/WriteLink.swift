import CCBoardView
import CCCoreLink
import CCStudioModel
import Foundation

/// The confirmation's link to the core (CC-29): the one place in the app that calls the
/// core's `board.write`, and only with a ``ConfirmedWrite``, which only the confirmation
/// makes, once the person's Touch ID or the Mac's password passed. Since CC-60 it is also the
/// one place that calls the core's `session.start`, the same way, and since CC-62 the one place
/// that asks the core to run cycle, for a close or a send-back, and since CC-83 a hand-in,
/// confirmed to go that way; and since CC-75 the one place that calls the core's
/// `account.write`. A test reads every source file of the app to hold it so.
public struct CoreWriter: WriteSending {
    private let core: (any CoreCalling)?
    /// How long a close, a send-back or a hand-in run as cycle is waited for (CC-62, CC-83): the
    /// core ends cycle after 10 minutes, and says so within a minute more.
    private let cyclePatience: Duration

    /// A writer through `core`, the supervisor, or nothing when the build has no core.
    public init(core: (any CoreCalling)?, cyclePatience: Duration = .seconds(11 * 60)) {
        self.core = core
        self.cyclePatience = cyclePatience
    }

    public func send(_ write: ConfirmedWrite) async -> WriteOutcome {
        // CC-62, CC-83: a close, a send-back or a hand-in confirmed to run as cycle in the task's worktree.
        if write.cycle != nil { return await runAsCycle(write) }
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
        case .accountWrite(let params):
            // CC-75: a new project, or a repository added to one, as the person signed in.
            do {
                return Self.accountOutcome(try await core.sendAccountWrite(params))
            } catch {
                return Self.accountOutcome(of: error)
            }
        }
    }

    // MARK: - A project or a repository (CC-75)

    /// What the core's answer to a project write means: done, what the board made, which the
    /// sheet's next step needs; refused, in the board's words; failed, whether it left the Mac.
    static func accountOutcome(_ answer: AccountWrite.Answer) -> WriteOutcome {
        switch answer.status {
        case .done:
            var made = WriteMade()
            switch (answer.action, answer.project, answer.repo) {
            case (.projectCreate, let project?, _):
                made.project = .project(id: project.id, name: project.name)
            case (.projectRepo, _, let repo?):
                // A board CC reads none under, which it offers no pairing of: the window shows it.
                guard let board = BoardName(tenant: repo.project, repo: repo.id) else { return .done(recordedBy: nil, made: nil) }
                made.project = .repo(board, name: repo.name)
            default:
                return .failed(message: "The board answered without what it made, so there is nothing to show.", sent: true)
            }
            return .done(recordedBy: nil, made: made)
        case .refused:
            return .refused(http: answer.http ?? 400, message: answer.message ?? "The board refused it.", failures: answer.failures ?? [])
        case .failed:
            return .failed(message: answer.message ?? "The core could not send it.", sent: answer.sent ?? true)
        }
    }

    /// What an error a project write's call met means: whether it may have left the Mac.
    static func accountOutcome(of error: any Error) -> WriteOutcome {
        let mayHave = "The board may have done it: Settings' Account tab shows it after its next read."
        switch error {
        case CoreProcess.Failure.refused(let refusal):
            switch refusal.code {
            case .timeout, .internal:
                return .failed(message: "\(refusal.message) \(mayHave)", sent: true)
            default:
                // The core refused the request before it sent anything: params it does not take.
                return .failed(message: refusal.message, sent: false)
            }
        case CoreProcess.Failure.notStarted, CoreSupervisor.Failure.notStarted, CoreSupervisor.Failure.notReady:
            return .failed(message: "\(CoreTrouble.describe(error)) Nothing was sent.", sent: false)
        default:
            // The core went away, or did not answer, while it held the write.
            return .failed(message: "\(CoreTrouble.describe(error)) \(mayHave)", sent: true)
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

    // MARK: Run as cycle (CC-62)

    /// Sets a confirmed close, send-back or hand-in going as cycle, once, and waits for its end,
    /// asking the core again each time its wait runs out, as a pairing's end is waited for. Nothing is
    /// asked to run again: a run that did not say how it ended may have done the move. The one
    /// place in the app that asks the core to run cycle, and only with a ``ConfirmedWrite``.
    private func runAsCycle(_ write: ConfirmedWrite) async -> WriteOutcome {
        guard let core, let run = write.cycle else {
            return .ran(CycleRan(end: .failed(message: "CC's core is not running, so cycle was not run.", ran: false)))
        }
        let started: CycleRun.Result
        do {
            started = try await core.runCycle(run)
        } catch {
            return .ran(CycleRan(end: .failed(message: Self.startTrouble(error), ran: Self.mayHaveStarted(error))))
        }
        guard started.status == .running, let id = started.run else {
            return .ran(CycleRan(end: .failed(message: started.message ?? "The core did not set cycle going.", ran: false)))
        }
        let deadline = ContinuousClock.now + cyclePatience
        while true {
            do {
                return .ran(Self.ran(try await core.waitCycle(id)))
            } catch where CoreTrouble.isTimeout(error) || Self.isBusy(error) {
                // cycle runs on: ask again, after a moment when the core itself did not answer.
                if ContinuousClock.now >= deadline {
                    return .ran(
                        CycleRan(end: .failed(message: "CC stopped waiting for cycle, which the core did not say ended. It may have done it.", ran: true)))
                }
                if Self.isBusy(error) { try? await Task.sleep(for: .milliseconds(500)) }
            } catch {
                return .ran(CycleRan(end: .failed(message: "\(CoreTrouble.describe(error)) cycle was running, so it may have done it.", ran: true)))
            }
        }
    }

    /// No answer from a core that is busy or starting.
    static func isBusy(_ error: any Error) -> Bool {
        switch error {
        case CoreProcess.Failure.timedOut, CoreSupervisor.Failure.notReady: true
        default: false
        }
    }

    /// Whether cycle may have been set going when its request met `error`: not when the core
    /// refused the request, or was not there to take it.
    static func mayHaveStarted(_ error: any Error) -> Bool {
        switch error {
        case CoreProcess.Failure.refused(let refusal): refusal.code == .timeout || refusal.code == .internal
        case CoreProcess.Failure.notStarted, CoreSupervisor.Failure.notStarted, CoreSupervisor.Failure.notReady: false
        default: true
        }
    }

    static func startTrouble(_ error: any Error) -> String {
        mayHaveStarted(error)
            ? "\(CoreTrouble.describe(error)) cycle may have started: the page shows it after the board's next read."
            : "\(CoreTrouble.describe(error)) cycle was not run."
    }

    /// cycle's end as the sheet says it, with what it printed.
    static func ran(_ end: CycleWait.Result) -> CycleRan {
        let stdout = end.stdout ?? ""
        let stderr = end.stderr ?? ""
        let cut = end.cut ?? false
        switch end.status {
        case .done:
            return CycleRan(end: .done, stdout: stdout, stderr: stderr, cut: cut)
        case .refused:
            return CycleRan(end: .refused(exit: end.exit ?? 1), stdout: stdout, stderr: stderr, cut: cut)
        case .failed:
            return CycleRan(
                end: .failed(message: end.message ?? "cycle did not say how it ended.", ran: end.ran ?? true), stdout: stdout, stderr: stderr,
                cut: cut)
        case .unknown:
            return CycleRan(
                end: .failed(message: "CC's core started again while cycle ran, and no longer knows how it ended. It may have done it.", ran: true))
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
                // CC-82: with its machine id, which is not secret, for the wait of its first call.
                return .made(MadeCredential(kind: .connector, value: url, machine: answer.machine))
            default:
                return .failed(message: "\(answer.board) answered without what it made, so there is nothing to show.", sent: true)
            }
        case .done where answer.action.isAdmin:
            return .changed(note: answer.note)
        case .done:
            // CC-38: what a task's write made, when its answer says it; CC-40: what a move moved,
            // the branch its grant binds and when the grant ends; CC-39: what a plan's write made
            // or changed.
            var made = WriteMade(
                task: answer.task, item: answer.item, request: answer.request, draft: answer.draft, branch: answer.branch,
                expires: answer.expires, noteKept: answer.noteKept, plan: answer.plan, rev: answer.rev, proposal: answer.proposal,
                failed: answer.failed ?? [])
            made.overlaps = answer.overlaps  // CC-73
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
        // CC-62, CC-83: and a close, a send-back or a hand-in looks for the task's worktree, to run as cycle there.
        WriteDesk(authenticator: authenticator, sender: CoreWriter(core: core), studio: studio, finder: CoreWorktreeFinder(core: core))
    }
}
