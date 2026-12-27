import Foundation

/// The ways the Studio draws the boards paired with this Mac (CC-50). Rooms is the Studio as
/// it has been: one room, for the board shown. Every other world draws every paired board at
/// once, from the ``WorldScreen`` that ``WorldPresenter`` makes of the Studio's state, and
/// emits only a ``WorldIntent``. Each world is a task of its own, which adds a case, with its
/// name and what VoiceOver reads for it: the Office is CC-55's, Orbit CC-56's, and the Terminal
/// CC-63's.
///
/// The person's world is kept in the app's defaults, as the appearance is: a value this build
/// does not know, or none, reads as Rooms. The switcher lists the worlds only while there are
/// two or more: with Rooms alone, the Studio looked as it did.
public enum World: String, CaseIterable, Sendable {
    /// One room at a time, for the board shown: the Studio as it is.
    case rooms
    /// Every paired board as a room on one floor, the board chosen first, and the person's own
    /// office for what waits on them across every board (CC-55): ``OfficeLayout``.
    case office
    /// The person at the centre, every board round them, what needs them sooner drawn closer
    /// (CC-56): ``OrbitLayout``.
    case orbit
    /// Every board's agent sessions in one table, what waits on the person above it and the
    /// latest events below, driven by keys and a line of commands that only open places (CC-63):
    /// ``TerminalLayout``.
    case terminal

    /// Its name in the switcher: 'Rooms'.
    public var name: String {
        switch self {
        case .rooms: "Rooms"
        case .office: "Office"
        case .orbit: "Orbit"
        case .terminal: "Terminal"
        }
    }

    /// What VoiceOver reads for it in the switcher: its name, and how it shows the boards.
    public var voiceOver: String {
        switch self {
        case .rooms: "Rooms, one board at a time"
        case .office: "Office, every board as a room"
        case .orbit: "Orbit, every board around you"
        case .terminal: "Terminal, every board's sessions in one table"
        }
    }
}

/// The switcher over the Studio's boards (CC-50): one choice for each world, in the order
/// ``World`` lists them, the world shown selected. ``WorldPresenter/switcher(_:chosen:)`` makes
/// none while there are fewer than two worlds.
public struct WorldSwitcher: Equatable, Sendable {
    /// One world, as the switcher offers it.
    public struct Option: Equatable, Sendable, Identifiable {
        public let world: World
        /// 'Rooms'.
        public let name: String
        /// 'Rooms, one board at a time'.
        public let voiceOver: String
        /// The world the Studio shows.
        public let isSelected: Bool

        /// What choosing it emits: show the world.
        public var intent: WorldIntent { .show(world) }
        public var id: World { world }
    }

    /// What VoiceOver calls the switcher, as it calls Settings' appearances 'Appearance' (CC-77).
    public static let title = "World"

    /// The worlds, in order.
    public let options: [Option]
}
