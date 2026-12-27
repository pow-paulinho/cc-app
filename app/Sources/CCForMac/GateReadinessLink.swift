import CCBoardView
import CCCoreLink
import CCStudioModel

/// The scope form's word on how near a task is to the gate (CC-85), from the core's copy of the
/// board's rules. It asks the core alone, which answers from what its reader holds of the board
/// and sends nothing to the board for it; it writes nothing, and a form's write still goes through
/// the confirmation, as every write does. Nil, the form says the core said nothing, and still sends.
struct CoreGateReadinessReader: GateReadinessReading {
    let core: (any CoreCalling)?

    func readiness(board: BoardName, task: String, answers: GateReadiness.Answers) async -> GateReadiness.Readiness? {
        guard let core else { return nil }
        return try? await core.gateReadiness(board: board.description, task: task, answers: answers).readiness
    }
}
