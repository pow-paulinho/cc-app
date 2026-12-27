import CCBoardView
import Foundation

// A task's spec whole (CC-74): the scope form and the amendment of a started task's ask read it
// before they show a field, so that each field is edited in full, never from what the task's
// page shows of it: the page cuts a goal at 3,000 characters and lists 40 criteria, and a form
// that sent back what a page showed would cut what the board holds. The core reads it, one
// GET of the task within the pages' budget, and keeps nothing of it once answered.

/// Reads a task's spec whole: CCPairing's, through the core, in the app; a stand-in in the tests.
public protocol TaskSpecReading: Sendable {
    /// The spec of `task` on `board`, each field whole or named in the answer's cut; or why it
    /// could not be read, in the core's words or the app's.
    func spec(board: BoardName, task: String) async -> TaskSpecRead.Answer
}
