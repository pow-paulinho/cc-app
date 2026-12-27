import CCSessions
import Foundation

// Hand in, close and send back in the task's own worktree as methods (CC-62, CC-83), as
// core/PROTOCOL.md describes them under "Hand in, close and send back in the task's own
// worktree". The data is CCSessions', which links no core.

/// `worktree.find` answers which worktree of a board's checkout has a task's branch checked
/// out. Local to the Mac: the board is asked nothing, so it needs no key.
extension WorktreeFind: CoreMethod {
    public static let name = "worktree.find"
}

/// `cycle.run` sets a close, a send-back or a hand-in going as cycle in the task's worktree.
/// Only the confirmation's writer calls it, with a write the person confirmed behind Touch ID
/// or the Mac's password (CCPairing's CoreWriter): a test reads every source file of the app to
/// hold it so.
extension CycleRun: CoreMethod {
    public static let name = "cycle.run"
}

/// `cycle.wait` answers how a run of cycle ended, once it has; until then the core answers
/// `timeout`, and cycle runs on.
extension CycleWait: CoreMethod {
    public static let name = "cycle.wait"
}

extension CoreCalling {
    /// The worktree of `checkout` that has `branch` checked out, for `board`. git answers on the
    /// Mac within 5 seconds, so it costs no board's budget.
    public func worktreeFind(_ board: String, checkout: String, branch: String, timeout: Duration = .seconds(10)) async throws
        -> WorktreeFind.Result
    {
        try await call(WorktreeFind.self, WorktreeFind.Params(board: board, checkout: checkout, branch: branch), timeout: timeout)
    }

    /// Sets `run` going once, as cycle, once the core found its worktree again with git.
    public func runCycle(_ run: CycleRun.Params, timeout: Duration = .seconds(15)) async throws -> CycleRun.Result {
        try await call(CycleRun.self, run, timeout: timeout)
    }

    /// How the run `run` ended, waiting up to `timeout` for it: the core answers `timeout`
    /// while cycle runs on, and the caller asks again. The core ends cycle after 10 minutes.
    public func waitCycle(_ run: String, timeout: Duration = .seconds(50)) async throws -> CycleWait.Result {
        try await call(CycleWait.self, CycleWait.Params(run: run), timeout: timeout)
    }
}
