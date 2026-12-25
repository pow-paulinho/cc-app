import CCCoreLink
import Foundation

/// What pairing needs of the core: its pairing methods, a one-time link's among them
/// (CC-36), and boards.set again once a key is stored or deleted. The app's
/// ``CCCoreLink/CoreSupervisor`` is one; the tests have a fake, and the real core.
public protocol PairingCore: Sendable {
    func pairStart(base: String, label: String, timeout: Duration) async throws -> PairStart.Result
    /// Hands the core a one-time link to collect: pair.wait answers how it ends.
    func pairTicket(base: String, ticket: String, timeout: Duration) async throws -> PairTicket.Result
    func pairWait(_ pairing: String, timeout: Duration) async throws -> PairWait.Result
    func pairCancel(_ pairing: String, timeout: Duration) async throws -> PairCancel.Result
    func pairRevoke(base: String, key: String, timeout: Duration) async throws -> PairRevoke.Result
    /// Hands the core every paired board again, from the key store.
    func boardsChanged(timeout: Duration) async throws -> [BoardState]
}

extension CoreSupervisor: PairingCore {}

/// What went wrong between the app and its core, in words fit to show a person.
enum CoreTrouble {
    static func describe(_ error: any Error) -> String {
        switch error {
        case CoreProcess.Failure.refused(let refusal): return refusal.message
        case CoreProcess.Failure.ended(let status): return "CC's core stopped (status \(status))."
        case CoreProcess.Failure.timedOut: return "CC's core did not answer in time."
        case CoreProcess.Failure.stopped, CoreSupervisor.Failure.stopped: return "CC's core was stopped."
        case CoreProcess.Failure.notStarted, CoreSupervisor.Failure.notStarted: return "CC's core has not started."
        case CoreSupervisor.Failure.notReady: return "CC's core was not ready in time."
        case CoreSupervisor.Failure.failed(let reason): return reason
        default: return CoreMessages.redacted("\(error)")
        }
    }

    /// Whether the core went away while it held a request: what it held went with it.
    static func coreEnded(_ error: any Error) -> Bool {
        switch error {
        case CoreProcess.Failure.ended, CoreProcess.Failure.stopped, CoreProcess.Failure.unexpectedOutput,
            CoreSupervisor.Failure.stopped, CoreSupervisor.Failure.failed, CoreSupervisor.Failure.notStarted:
            true
        default:
            false
        }
    }

    /// The core's own answer that its time ran out: for pair.wait, still waiting.
    static func isTimeout(_ error: any Error) -> Bool {
        if case CoreProcess.Failure.refused(let refusal) = error, refusal.code == .timeout { return true }
        return false
    }
}
