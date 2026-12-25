import CCBoardView
import Foundation

// The lists an owner's administration reads with a person's session (CC-41), as
// core/PROTOCOL.md describes them under "An owner's administration". The data is CCBoardView's.

/// Reads one of a board's lists with the person's session: its organization's members, or the
/// machines paired with it. The core reads it once each time, never with the Mac's key.
extension AdminRead: CoreMethod {
    public static let name = "admin.read"

    public typealias Result = Answer
}

extension CoreCalling {
    /// Reads one of a board's lists. `timeout` is more than the core's own 10 seconds.
    public func readAdmin(_ board: String, list: AdminRead.List, timeout: Duration = .seconds(15)) async throws -> AdminRead.Answer {
        try await call(AdminRead.self, AdminRead.Params(board: board, list: list), timeout: timeout)
    }
}

extension BoardViewPoller {
    /// Reads one of a board's lists for a page the window shows (CC-41): the members page's,
    /// and the machines page's, which names who paired each from the members.
    public func readAdmin(_ board: String, list: AdminRead.List) async throws -> AdminRead.Answer {
        try await core.readAdmin(board, list: list)
    }
}
