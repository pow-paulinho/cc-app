import Foundation

/// Everything the Studio's controls do, and nothing else: open a place, read a board again,
/// open the pairing window, set the appearance, open Settings at its Notifications tab, propose a
/// decision, read more of a task's page (CC-33), copy a task's prompt or branch (CC-35),
/// save a board's export (CC-36), open a form that writes a task before the gate or asks for
/// access (CC-38), show another world (CC-50), choose a checkout, claude or cycle on this
/// Mac in an open panel (CC-57), and add or remove an SSH host on the sessions page's Machines
/// (CC-64). The Studio's views get one of these from
/// their model, and every control calls one of its fourteen members. The window sends nothing
/// to a board itself: a decision it proposes, and a form's write, open the confirmation
/// sheet, which sends it only once the person confirmed it behind Touch ID or the Mac's
/// password (CC-29), and every other decision is the console's.
public struct StudioActions: Sendable {
    /// Opens a place: a page inside the app, or, for what writes, the console in the default
    /// browser. The one route every row and button of the Studio, the menu and the pages
    /// takes.
    public var open: @MainActor @Sendable (Place) -> Void
    /// Asks the core to read a board now, as ⌘R and Retry do.
    public var readAgain: @MainActor @Sendable (BoardName) -> Void
    /// Opens the pairing window, as Pair a board… and Pair again do.
    public var showPairing: @MainActor @Sendable () -> Void
    /// Sets the app's appearance, in every window at once. No control of the Studio's calls it
    /// since the appearance moved to Settings' General tab (CC-77).
    public var setAppearance: @MainActor @Sendable (Appearance) -> Void
    /// Opens Settings at its Notifications tab, as This Mac's Notifications… does (CC-7, CC-77).
    public var showNotifications: @MainActor @Sendable () -> Void
    /// Proposes one decision, as a page's Approve and Deny do (CC-29): it opens the
    /// confirmation sheet, and sends nothing itself.
    public var decide: @MainActor @Sendable (ProposedWrite) -> Void
    /// Asks the core to read more of a task's page: its earlier events, or a Done task's
    /// audit record (CC-33). Nothing on the board changes.
    public var showMore: @MainActor @Sendable (Place, MoreOfPage) -> Void
    /// Puts text on the pasteboard, as a task's Copy prompt and Copy branch do (CC-35): the
    /// app's ``Pasteboard``, the Mac's general one.
    public var copy: @MainActor @Sendable (String) -> Void
    /// Reads a board's export through the core and saves it to a file the person chooses, as
    /// the room's Export does (CC-36). The one file the app writes from a board.
    public var exportBoard: @MainActor @Sendable (BoardName) -> Void
    /// Opens a form that writes a task before the gate, or asks for access, as New task…,
    /// Scope it… and Ask for access… do (CC-38): what it proposes goes through the same
    /// confirmation sheet, and it sends nothing itself.
    public var compose: @MainActor @Sendable (TaskFormKind) -> Void
    /// Opens one of a plan's steps, as the plans' and a plan's pages offer them (CC-39): a form
    /// or the plan's editor, or straight the confirmation sheet. It sends nothing itself.
    public var plan: @MainActor @Sendable (PlanStep) -> Void
    /// Shows another world, as the switcher and a world's own ``WorldIntent/show(_:)`` do
    /// (CC-50). The Studio's model keeps the choice in the app's defaults; nothing else changes.
    public var showWorld: @MainActor @Sendable (World) -> Void
    /// Opens an open panel for one of the sessions page's choices, as its Choose… buttons do
    /// (CC-57): a board's checkout on this Mac, which the core checks, or the claude or the cycle
    /// the app names. What is chosen is kept in the app's defaults, and nothing else changes.
    public var choose: @MainActor @Sendable (MacChoice) -> Void
    // CC-64
    /// Adds an SSH host to the sessions page's Machines, as its Add does, or removes one, as a
    /// host's Remove does. The name typed is checked before it is kept, in the app's defaults;
    /// nothing reaches a host but the core's one fixed read, while the window is open.
    public var hosts: @MainActor @Sendable (HostChange) -> Void

    public init(
        open: @escaping @MainActor @Sendable (Place) -> Void,
        readAgain: @escaping @MainActor @Sendable (BoardName) -> Void,
        showPairing: @escaping @MainActor @Sendable () -> Void,
        setAppearance: @escaping @MainActor @Sendable (Appearance) -> Void,
        showNotifications: @escaping @MainActor @Sendable () -> Void = {},
        decide: @escaping @MainActor @Sendable (ProposedWrite) -> Void = { _ in },
        showMore: @escaping @MainActor @Sendable (Place, MoreOfPage) -> Void = { _, _ in },
        copy: @escaping @MainActor @Sendable (String) -> Void = { _ in },
        exportBoard: @escaping @MainActor @Sendable (BoardName) -> Void = { _ in },
        compose: @escaping @MainActor @Sendable (TaskFormKind) -> Void = { _ in },
        plan: @escaping @MainActor @Sendable (PlanStep) -> Void = { _ in },
        showWorld: @escaping @MainActor @Sendable (World) -> Void = { _ in },
        choose: @escaping @MainActor @Sendable (MacChoice) -> Void = { _ in },
        // CC-64
        hosts: @escaping @MainActor @Sendable (HostChange) -> Void = { _ in }
    ) {
        self.open = open
        self.readAgain = readAgain
        self.showPairing = showPairing
        self.setAppearance = setAppearance
        self.showNotifications = showNotifications
        self.decide = decide
        self.showMore = showMore
        self.copy = copy
        self.exportBoard = exportBoard
        self.compose = compose
        self.plan = plan
        self.showWorld = showWorld
        self.choose = choose
        self.hosts = hosts
    }

    /// Actions that do nothing: the catalog's, whose buttons go nowhere.
    public static let none = StudioActions(open: { _ in }, readAgain: { _ in }, showPairing: {}, setAppearance: { _ in })

    /// Does what a control of the screen does.
    @MainActor public func perform(_ action: StudioAction) {
        switch action {
        case .open(let place): open(place)
        case .readAgain(let board): readAgain(board)
        case .showPairing: showPairing()
        case .setAppearance(let appearance): setAppearance(appearance)
        case .showNotifications: showNotifications()
        case .decide(let write): decide(write)
        case .showMore(let place, let part): showMore(place, part)
        case .copy(let text): copy(text)
        case .exportBoard(let board): exportBoard(board)
        case .compose(let kind): compose(kind)
        case .plan(let step): plan(step)
        case .showWorld(let world): showWorld(world)
        case .choose(let choice): choose(choice)
        // CC-64
        case .hosts(let change): hosts(change)
        }
    }

    /// Does what a world emits (CC-50): opens the place, or shows the world.
    @MainActor public func perform(_ intent: WorldIntent) {
        perform(intent.action)
    }
}

/// What one control of the Studio does: one of the fourteen members of ``StudioActions``.
public enum StudioAction: Hashable, Sendable {
    case open(Place)
    case readAgain(BoardName)
    case showPairing
    case setAppearance(Appearance)
    case showNotifications
    case decide(ProposedWrite)
    /// More of a task's page: its earlier events, or its audit record (CC-33).
    case showMore(Place, MoreOfPage)
    /// Puts the text on the pasteboard (CC-35).
    case copy(String)
    /// Export: the board's export, saved to a file the person chooses (CC-36).
    case exportBoard(BoardName)
    /// A form of CC-38's: New task…, File a task…, Scope it…, Ask for access…
    case compose(TaskFormKind)
    /// One of a plan's steps (CC-39).
    case plan(PlanStep)
    /// Another world (CC-50).
    case showWorld(World)
    /// An open panel for a board's checkout on this Mac, or for claude or cycle (CC-57).
    case choose(MacChoice)
    /// An SSH host added to the sessions page's Machines, or removed (CC-64).
    case hosts(HostChange)
}

extension WorldIntent {
    /// What the Studio does for it (CC-50): opens the place, or shows the world. A world emits
    /// nothing else, so it can make no other action.
    public var action: StudioAction {
        switch self {
        case .open(let place): .open(place)
        case .show(let world): .showWorld(world)
        }
    }
}

/// Where a task's Copy prompt and Copy branch put their text (CC-35): the Mac's general
/// pasteboard in the app, whose macOS layer alone touches it, and one that keeps what was
/// copied in tests. The Studio's actions copy through one of these.
@MainActor
public protocol Pasteboard: AnyObject, Sendable {
    /// Puts `text` on the pasteboard, in place of what it held.
    func copy(_ text: String)
    /// Puts a secret on the pasteboard, as one that clipboard histories are asked not to keep:
    /// a credential the board made (CC-41).
    func copySecret(_ text: String)
}

extension Pasteboard {
    public func copySecret(_ text: String) {
        copy(text)
    }
}

/// A pasteboard that keeps what was copied, in memory, and touches no other: tests'.
@MainActor
public final class HeldPasteboard: Pasteboard {
    /// What was copied, oldest first.
    public private(set) var copied: [String] = []

    public init() {}

    public func copy(_ text: String) {
        copied.append(text)
    }

    /// How many of what was copied were secrets (CC-41).
    public private(set) var secrets = 0

    public func copySecret(_ text: String) {
        copied.append(text)
        secrets += 1
    }
}

/// How the app looks: as the Mac does, or always light, or always dark.
public enum Appearance: String, CaseIterable, Sendable {
    case system, light, dark

    /// Its name, as Settings' General tab and the onboarding show it (CC-77), from their words.
    public var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// The app's defaults: the only keys it writes. AppKit writes some of its own.
public enum AppDefaults {
    /// The appearance a person chose: `system`, `light` or `dark`.
    public static let appearance = "appearance"
    /// Whether the onboarding has run to its end (CC-15).
    public static let onboardingFinished = "onboardingFinished"
    /// The kinds of notification a person turned off, by board (CC-7): every kind is on
    /// until then, and the key is written only once one is off.
    public static let notifications = "notifications"
    /// Whether the Island shows (CC-28): it does until a person turns it off, and the key is
    /// written only while it is off.
    public static let showIsland = "showIsland"
    /// The world a person chose (CC-50): `rooms` until they choose another. Written once a person
    /// chooses one.
    public static let world = "world"
    // CC-57: the sessions page's choices (``MacSetupStore``), each written once a person chose it.
    /// Each board's checkout on this Mac, as the core accepted it: its top folder by `tenant/repo`.
    public static let checkouts = "checkouts"
    /// The claude a person chose in an open panel, by its absolute path.
    public static let claudePath = "claudePath"
    /// The cycle a person chose in an open panel, by its absolute path.
    public static let cyclePath = "cyclePath"
    // CC-64: the sessions page's Machines (``HostsStore``), written once a person named a host.
    /// The SSH hosts a person named, in their order: none removes the key.
    public static let sshHosts = "sshHosts"
    /// CC-65: the codex a person chose in an open panel (``MacSetupStore``), by its absolute path.
    public static let codexPath = "codexPath"
    /// Every key the app owns.
    public static let owned: Set<String> = [
        appearance, onboardingFinished, notifications, showIsland, world, checkouts, claudePath, cyclePath,
        // CC-64
        sshHosts,
        // CC-65
        codexPath,
    ]
}

/// The appearance a person chose, kept in the app's defaults under one key, `appearance`.
/// Settings' General tab and the onboarding set it (CC-77), as the Studio's sidebar and CC's
/// menu did before. It holds a choice and nothing else: the app applies it to its windows.
@MainActor
public final class AppearanceStore {
    private let defaults: UserDefaults?
    private var held: Appearance

    /// A store in `defaults`: the app's, `.standard`.
    public init(defaults: UserDefaults) {
        self.defaults = defaults
        held = defaults.string(forKey: AppDefaults.appearance).flatMap(Appearance.init(rawValue:)) ?? .system
    }

    /// A store that keeps its choice in memory only: the catalog's fixtures, which write nothing.
    public init(holding appearance: Appearance) {
        defaults = nil
        held = appearance
    }

    /// The choice: System until a person picks another.
    public var appearance: Appearance {
        get { held }
        set {
            held = newValue
            defaults?.set(newValue.rawValue, forKey: AppDefaults.appearance)
        }
    }
}

/// The world a person chose (CC-50), kept in the app's defaults under one key, `world`, as the
/// appearance is. A value this build does not know, a world of a later build say, or none,
/// reads as Rooms, and stays in the defaults until a person chooses a world. The switcher sets
/// it; it holds a choice and nothing else.
@MainActor
public final class WorldStore {
    private let defaults: UserDefaults?
    private var held: World

    /// A store in `defaults`: the app's, `.standard`.
    public init(defaults: UserDefaults) {
        self.defaults = defaults
        held = defaults.string(forKey: AppDefaults.world).flatMap(World.init(rawValue:)) ?? .rooms
    }

    /// A store that keeps its choice in memory only: tests' and the catalog's, which write nothing.
    public init(holding world: World) {
        defaults = nil
        held = world
    }

    /// The choice: Rooms until a person picks another.
    public var world: World {
        get { held }
        set {
            held = newValue
            defaults?.set(newValue.rawValue, forKey: AppDefaults.world)
        }
    }
}
