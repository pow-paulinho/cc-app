import CCStudioModel
import Foundation

extension StudioFixtures {
    /// pow/commitcycle's room, its Export under way, failed or saved (CC-36).
    static func exported(_ status: BoardExportStatus) -> StudioState {
        var state = read([commitcycleView(), ccAppView()], showing: commitcycle)
        state.exportChanged(commitcycle, status)
        return state
    }
}
