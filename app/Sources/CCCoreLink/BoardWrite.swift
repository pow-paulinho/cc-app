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
    /// seconds for the board's answer, so that the core's answer comes first. An action that
    /// makes a credential goes as `board.mint`, whose answer is secret (CC-41).
    public func sendWrite(_ params: BoardWrite.Params, timeout: Duration = .seconds(20)) async throws -> BoardWrite.Answer {
        if params.action.isMint { return try await call(BoardMint.self, params, timeout: timeout) }
        return try await call(BoardWrite.self, params, timeout: timeout)
    }
}

// MARK: - CC-41

/// Makes a credential a person confirmed, once, with their session: an invite ticket or a
/// connector. Its answer carries what the board made, so it is secret: neither side logs it.
/// Only ``CoreCalling/sendWrite(_:timeout:)`` calls it, for the actions it takes.
public enum BoardMint: CoreMethod {
    public static let name = "board.mint"
    public static let resultIsSecret = true

    public typealias Params = BoardWrite.Params
    public typealias Result = BoardWrite.Answer
}
