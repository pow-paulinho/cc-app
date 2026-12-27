import CCBoardView
import CCCoreLink
import CCStudioModel
import Foundation

/// The forms' read of a task's spec whole through the core (CC-74): the scope form's and the
/// amendment's. It writes nothing: their writes go through the confirmation, as every write does.
public struct CoreTaskSpecReader: TaskSpecReading {
    private let core: (any CoreCalling)?

    /// A reader through `core`, the supervisor, or nothing when the build has no core.
    public init(core: (any CoreCalling)?) {
        self.core = core
    }

    public func spec(board: BoardName, task: String) async -> TaskSpecRead.Answer {
        guard let core else {
            return TaskSpecRead.Answer(board: board.description, task: task, status: .unreachable, message: "CC's core is not running, so nothing was read.")
        }
        do {
            return try await core.taskSpec(board: board.description, task: task)
        } catch {
            return TaskSpecRead.Answer(board: board.description, task: task, status: .unreachable, message: CoreTrouble.describe(error))
        }
    }
}
