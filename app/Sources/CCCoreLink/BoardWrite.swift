import CCBoardView
import Foundation

// The core's one write method (CC-29), as core/PROTOCOL.md describes it under "Writes". The
// data is CCBoardView's. Only the confirmation a person passes behind Touch ID or the Mac's
// password calls it: CCPairing's CoreWriter is its one caller in the app, and a test holds
// every source file to that.

/// Sends one write a person confirmed: an action of the core's closed list and its fields.
/// The core sends it once, never again, and answers how it ended.
extension BoardWrite: CoreMethod {
    public static let name = "board.write"

    public typealias Result = Answer
}

extension CoreCalling {
    /// Sends one write a person confirmed, once. `timeout` is more than the core's own 10
    /// seconds for the board's answer, so that the core's answer comes first.
    public func sendWrite(_ params: BoardWrite.Params, timeout: Duration = .seconds(20)) async throws -> BoardWrite.Answer {
        try await call(BoardWrite.self, params, timeout: timeout)
    }
}
