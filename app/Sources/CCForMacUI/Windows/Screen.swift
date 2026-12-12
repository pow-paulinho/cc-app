import CoreGraphics

/// A screen of the app: what opens in a window, and what the catalog draws.
///
/// A screen task declares one, with the view that draws it, and opens it with
/// ``CCWindowController/show(_:content:)``; it also adds an entry for it to ``CCCatalog``,
/// with its states and their fixture data, so that RenderScreens draws it in CI.
public struct CCScreen: Sendable, Equatable, Identifiable {
    /// A short name, unique among the screens: the window's identifier, and the first part
    /// of the name of every picture drawn of it.
    public let id: String
    /// The window's title, in the app's copy: "CC" in a title, never the full name.
    public let title: String
    /// The smallest content size the screen works at, in points. The window cannot be made
    /// smaller, and the catalog draws the screen at this size and, if a person can resize
    /// its window, at ``CCCatalog/wideSize``.
    public let minimumSize: CGSize
    /// Whether a person can resize the window. One that cannot keeps ``minimumSize``, which
    /// fits everything it shows, and the catalog draws it at that size only.
    public let isResizable: Bool

    public init(id: String, title: String, minimumSize: CGSize, isResizable: Bool = true) {
        self.id = id
        self.title = title
        self.minimumSize = minimumSize
        self.isResizable = isResizable
    }
}
