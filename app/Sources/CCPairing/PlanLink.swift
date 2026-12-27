import CCBoardView
import CCCoreLink
import CCStudioModel
import Foundation

/// The plan editor's reads through the core (CC-39): a plan's body whole, and what a change
/// would do. Neither writes: a change goes through the confirmation, as every write does.
public struct CorePlanReader: PlanReading {
    private let core: (any CoreCalling)?

    /// A reader through `core`, the supervisor, or nothing when the build has no core.
    public init(core: (any CoreCalling)?) {
        self.core = core
    }

    public func body(board: BoardName, plan: String) async -> PlanBodyRead.Answer {
        guard let core else {
            return PlanBodyRead.Answer(board: board.description, plan: plan, status: .unreachable, message: "CC's core is not running, so nothing was read.")
        }
        do {
            return try await core.planBody(board: board.description, plan: plan)
        } catch {
            return PlanBodyRead.Answer(board: board.description, plan: plan, status: .unreachable, message: CoreTrouble.describe(error))
        }
    }

    public func preview(board: BoardName, action: BoardPreview.Action, fields: BoardPreview.Fields) async -> BoardPreview.Answer {
        guard let core else {
            return BoardPreview.Answer(
                board: board.description, action: action, status: .failed, message: "CC's core is not running, so nothing was sent.", sent: false)
        }
        do {
            return try await core.previewChange(BoardPreview.Params(board: board.description, action: action, fields: fields))
        } catch {
            // As a write's: whether the request may have left the Mac. A preview writes nothing either way.
            let sent: Bool
            switch error {
            case CoreProcess.Failure.refused(let refusal): sent = refusal.code == .timeout || refusal.code == .internal
            case CoreProcess.Failure.notStarted, CoreSupervisor.Failure.notStarted, CoreSupervisor.Failure.notReady: sent = false
            default: sent = true
            }
            let message: String
            if case CoreProcess.Failure.refused(let refusal) = error { message = refusal.message } else { message = CoreTrouble.describe(error) }
            return BoardPreview.Answer(board: board.description, action: action, status: .failed, message: message, sent: sent)
        }
    }
}

/// The Studio's desk for a plan's steps, as the app makes it and the tests make it too: its
/// writes go through `writes`, the one confirmation, and its reads through the core.
@MainActor
public enum PlanLink {
    public static func desk(core: (any CoreCalling)?, writes: WriteDesk, studio: StudioModel) -> PlanDesk {
        PlanDesk(writes: writes, reader: CorePlanReader(core: core), studio: studio)
    }
}
