import CCSessions
import Foundation

// A session's start through the gate as a method (CC-60), as core/PROTOCOL.md describes it under
// "Starting a session". The data is CCSessions', which links no core. Only the confirmation
// sheet's writer calls it, with a write the person confirmed behind Touch ID or the Mac's
// password: a source test holds it so.

/// `session.start` fetches origin's main in the board's checkout, cuts the task's worktree beside
/// it, runs `cycle start` there and then claude through the app's herdr-core; or runs claude
/// alone in the worktree it cut. The board is asked nothing by the core: cycle asks it, as the
/// person's own login.
extension SessionStart: CoreMethod {
    public static let name = "session.start"
}

extension CoreCalling {
    /// Starts the session `params` names, and answers how it ended. Local to the Mac, as git,
    /// cycle and herdr-core answer: the core keeps the whole start within the minute it is given.
    public func startSession(_ params: SessionStart.Params, timeout: Duration = .seconds(60)) async throws -> SessionStart.Result {
        try await call(SessionStart.self, params, timeout: timeout)
    }
}
