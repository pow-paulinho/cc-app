import Foundation

/// What the app does as the Studio's window opens, comes forward and closes. Each runs once
/// the one before it has finished. ``CCStudioWindow`` hears the window's events and calls
/// these; the app's are `StudioLink`'s, which hand them to the board reader.
public struct StudioWindowEvents: Sendable {
    public var opened: @MainActor @Sendable () async -> Void
    public var cameForward: @MainActor @Sendable () async -> Void
    public var closed: @MainActor @Sendable () async -> Void

    public init(
        opened: @escaping @MainActor @Sendable () async -> Void,
        cameForward: @escaping @MainActor @Sendable () async -> Void,
        closed: @escaping @MainActor @Sendable () async -> Void
    ) {
        self.opened = opened
        self.cameForward = cameForward
        self.closed = closed
    }

    /// Events that do nothing.
    public static let none = StudioWindowEvents(opened: {}, cameForward: {}, closed: {})
}
