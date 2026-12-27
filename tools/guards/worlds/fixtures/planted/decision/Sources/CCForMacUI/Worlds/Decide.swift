import CCBoardView
import CCStudioModel
import SwiftUI

/// A world that makes a decision, as a world may not: it emits a place to open, and the page
/// there decides, behind Touch ID.
struct Approves: View {
    let actions: StudioActions // expect: names StudioActions
    let write: ProposedWrite // expect: names ProposedWrite

    var body: some View {
        Button("Approve") {
            actions.decide(write)
            _ = StudioAction.decide(write) // expect: names StudioAction
            _ = BoardWrite.self // expect: names BoardWrite
            _ = WriteConfirmation.self // expect: names WriteConfirmation
            _ = PlanDesk.self // expect: names PlanDesk
            _ = TaskMove.self // expect: names TaskMove
            _ = LAContext() // expect: names LAContext
        }
    }

    /// A world's own desk is its own.
    struct Desk {}
}
