import CCBoardView
import CCCoreLink
import CCStudioModel
import Foundation

/// The desk's look for a task's worktree (CC-62), through the core: git lists the worktrees of
/// the board's checkout, and writes nothing. A core that is not there, or does not answer, is a
/// failure in its words, and the move goes to the board, saying so.
public struct CoreWorktreeFinder: WorktreeFinding {
    private let core: (any CoreCalling)?

    public init(core: (any CoreCalling)?) {
        self.core = core
    }

    public func find(board: BoardName, place: CyclePlace) async -> WorktreeFind.Result {
        func failed(_ message: String) -> WorktreeFind.Result {
            WorktreeFind.Result(board: board.description, checkout: place.checkout, branch: place.branch, status: .failed, message: message)
        }
        guard let core else { return failed("CC's core is not running.") }
        do {
            return try await core.worktreeFind(board.description, checkout: place.checkout, branch: place.branch)
        } catch {
            return failed(CoreTrouble.describe(error))
        }
    }
}
