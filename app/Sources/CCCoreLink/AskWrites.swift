import CCBoardView
import Foundation

// The core's read of a task's spec whole (CC-74), as core/PROTOCOL.md describes it under "The
// ask after the gate, a person's cancel, and a task's spec whole". The data is CCBoardView's.
// The amendment of the ask and the person's cancel go through `board.write` (BoardWrite.swift),
// as every write does, and only from the confirmation a person passes behind Touch ID or the
// Mac's password.

/// A task's spec whole, for a person to change: the scope form's and the amendment's.
extension TaskSpecRead: CoreMethod {
    public static let name = "task.spec"

    public typealias Result = Answer
}

extension CoreCalling {
    /// A task's spec whole, as the board holds it.
    public func taskSpec(board: String, task: String, timeout: Duration = .seconds(20)) async throws -> TaskSpecRead.Answer {
        try await call(TaskSpecRead.self, TaskSpecRead.Params(board: board, task: task), timeout: timeout)
    }
}
