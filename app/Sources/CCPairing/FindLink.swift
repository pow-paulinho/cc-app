import CCBoardView
import CCCoreLink
import CCStudioModel
import Foundation

/// ⌘K's link to the core (CC-24), as the app makes it and the tests make it too: the panel's
/// model asks the core's `find`, reads the core's state from the Studio's model, and opens
/// each place through the Studio's own action. Nothing here reads a board: the core answers
/// from what its reader already holds.
@MainActor
public enum FindLink {
    /// The panel's model for `studio`, asking `core`, the supervisor, or nothing when the build
    /// has no core; `close` closes the panel. It searches again each time the Studio's state
    /// changes while the panel is open: the core started, or read a board.
    public static func model(
        asking core: (any CoreCalling)?, studio: StudioModel, close: @escaping @MainActor () -> Void
    ) -> FindModel {
        let model = FindModel(
            ask: { query, limit in
                guard let core else { throw CancellationError() }
                return try await core.find(query, limit: limit)
            },
            core: { studio.state.core }, context: { studio.context }, actions: studio.actions, close: close,
            mac: { studio.state.mac })
        studio.observe { [weak model] in model?.studioChanged() }
        return model
    }
}
