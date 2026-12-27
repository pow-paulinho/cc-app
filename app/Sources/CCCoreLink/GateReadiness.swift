import CCBoardView
import Foundation

// How near a task is to the gate as a method (CC-85), as core/PROTOCOL.md describes it under
// "How near a task is to the gate". The data is CCBoardView's.

/// `gate.readiness` answers how near a task is to the gate with the answers a person is typing
/// in its scope form, by the board's own rules, from what the core already holds. The core
/// sends no request to the board for it, writes nothing, and logs nothing of the answers.
extension GateReadiness: CoreMethod {
    public static let name = "gate.readiness"

    public struct Params: Codable, Sendable, Equatable {
        /// `tenant/repo`.
        public var board: String
        public var task: String
        public var answers: Answers

        public init(board: String, task: String, answers: Answers) {
            self.board = board
            self.task = task
            self.answers = answers
        }
    }

    public typealias Result = Answer
}

extension CoreCalling {
    /// How near `task` on `board` is to the gate with `answers`, by the board's rules. Local to
    /// the core, which reads nothing for it: it costs no board's budget.
    public func gateReadiness(board: String, task: String, answers: GateReadiness.Answers, timeout: Duration = .seconds(5))
        async throws -> GateReadiness.Answer
    {
        try await call(GateReadiness.self, GateReadiness.Params(board: board, task: task, answers: answers), timeout: timeout)
    }
}
