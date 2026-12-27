import CCBoardView
import Foundation

// The core's plan methods besides its one write (CC-39), as core/PROTOCOL.md describes them
// under "Writes", "Plans". The data is CCBoardView's. A plan's writes go through
// `board.write` (BoardWrite.swift), as every write does, and only from the confirmation a
// person passes behind Touch ID or the Mac's password.

/// What a change to a plan would do: the board answers it and writes nothing, so it is not
/// confirmed behind Touch ID; the change it shows is, when the person sends it.
extension BoardPreview: CoreMethod {
    public static let name = "board.preview"

    public typealias Result = Answer
}

/// A plan's body whole, for a person to change.
extension PlanBodyRead: CoreMethod {
    public static let name = "plan.body"

    public typealias Result = Answer
}

extension CoreCalling {
    /// What a change to a plan would do. The core sends it once, as it sends a write.
    public func previewChange(_ params: BoardPreview.Params, timeout: Duration = .seconds(20)) async throws -> BoardPreview.Answer {
        try await call(BoardPreview.self, params, timeout: timeout)
    }

    /// A plan's body whole, as the board holds it.
    public func planBody(board: String, plan: String, timeout: Duration = .seconds(20)) async throws -> PlanBodyRead.Answer {
        try await call(PlanBodyRead.self, PlanBodyRead.Params(board: board, plan: plan), timeout: timeout)
    }
}
