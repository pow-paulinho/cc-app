import Foundation

/// What a world emits (CC-50), and nothing else: open a place, a page inside the app or a pull
/// request or a commit on github.com as ``Place`` allows, or show another world. The Studio
/// turns each into one of its own actions and does it. A world decides nothing, copies
/// nothing, writes nothing and asks for no read: those stay on the Studio's pages.
public enum WorldIntent: Hashable, Sendable {
    /// Opens a place: one of a board's pages inside the app, over the world; the board's room,
    /// which makes it the board the person chose; or a pull request or a commit of its
    /// repository on github.com.
    case open(Place)
    /// Shows another world.
    case show(World)
}
