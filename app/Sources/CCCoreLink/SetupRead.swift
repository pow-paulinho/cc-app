import CCBoardView
import Foundation

// What a setup wrote into a board's repository (CC-82), as core/PROTOCOL.md describes it under
// "The guided setup". The data is CCBoardView's.

/// What a setup wrote, as the board renders it from its zone map: the core reads it with this
/// Mac's key, once each time, and holds nothing of it.
extension SetupRead: CoreMethod {
    public static let name = "setup.read"

    public typealias Result = Answer
}

extension CoreCalling {
    /// What a setup wrote into `board`'s repository. `timeout` leaves the core's read room to
    /// wait for the pages' budget and to try again, as a plan's body does.
    public func readSetup(_ board: String, timeout: Duration = .seconds(20)) async throws -> SetupRead.Answer {
        try await call(SetupRead.self, SetupRead.Params(board: board), timeout: timeout)
    }
}
