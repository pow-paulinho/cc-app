import Foundation

/// How the Island was opened, which decides whether it takes the keyboard.
public enum IslandOpening: Sendable, Equatable {
    /// The pointer rested on it: it shows, and leaves the keyboard where it was.
    case hover
    /// A click on it: it takes the keyboard, with no row chosen.
    case click
    /// Its shortcut, or Open the Island in CC's menu: it takes the keyboard, its first row chosen.
    case keyboard
}

/// The Island's own state: whether it is open, how it was opened, and the row the keyboard
/// chose. Nothing else: what it shows is the Studio's.
public struct IslandState: Equatable, Sendable {
    public var isOpen = false
    /// How it was opened: nil while it is closed.
    public var openedBy: IslandOpening?
    /// The row Return opens: nil until the keyboard chooses one.
    public var selected: IslandRow.Key?

    public init(isOpen: Bool = false, openedBy: IslandOpening? = nil, selected: IslandRow.Key? = nil) {
        self.isOpen = isOpen
        self.openedBy = openedBy
        self.selected = selected
    }

    /// Whether the open Island takes the keyboard: opened by a click or from the keyboard, not
    /// by the pointer resting on it.
    public var takesKeyboard: Bool {
        isOpen && openedBy != .hover
    }
}

/// What the Island's panel draws and what its pointer and keys do: the app's ``IslandModel``,
/// or a catalog fixture held in one state. The panel hands it each event; it decides nothing
/// itself.
@MainActor
public protocol IslandViewModel: AnyObject {
    /// What the Island shows now.
    var screen: IslandScreen { get }
    /// Whether it is open, how, and the row chosen.
    var state: IslandState { get }
    /// Opens the Island, or, opened by the pointer, has it take the keyboard.
    func open(_ how: IslandOpening)
    /// A click on the collapsed Island, or on its top while it is open: it opens and takes the
    /// keyboard; opened by a click or the keyboard, it closes.
    func toggle()
    /// Escape, a click elsewhere, or the Island losing the keyboard: it closes.
    func close()
    /// The pointer left the Island: it closes.
    func pointerLeft()
    /// Up or Down, Tab or Shift-Tab: the choice moves one row, and stops at the first and the last.
    func move(_ direction: IslandMove)
    /// Return: the chosen row's page opens inside the app, and the Island closes.
    func openSelected()
    /// A click on a row: its page opens inside the app, and the Island closes.
    func open(_ row: IslandRow.Key)
    /// What the Studio holds changed. Open, the Island draws it again; closed, it draws its
    /// glance again where that changed (CC-78), as the wings beside the notch come and go with
    /// what waits.
    func studioChanged()
    /// Called after every change of what the Island shows: the panel's, to draw it again.
    var onChange: (@MainActor () -> Void)? { get set }
}

/// The Island's model (CC-28). It shows what the Studio holds, through ``IslandPresenter``, and
/// a row opens its place through the Studio's own ``StudioActions/open``: a page inside the
/// app. It never decides anything on a board, and it asks nothing of the core.
@MainActor
public final class IslandModel: IslandViewModel {
    public private(set) var state = IslandState() {
        didSet {
            guard state != oldValue else { return }
            onChange?()
        }
    }
    public var onChange: (@MainActor () -> Void)?

    private let source: @MainActor () -> IslandScreen
    private let openPlace: @MainActor (Place) -> Void
    /// The glance the closed Island was last told to draw for a change of the Studio: nil until
    /// then, and while it is open.
    private var glance: IslandCollapsed?

    /// A model that shows what `screen` makes now, the Studio's state through the presenter,
    /// and opens a row's place through `open`, the Studio's own action.
    public init(screen: @escaping @MainActor () -> IslandScreen, open: @escaping @MainActor (Place) -> Void) {
        self.source = screen
        self.openPlace = open
    }

    public var screen: IslandScreen {
        source()
    }

    public func open(_ how: IslandOpening) {
        var next = state
        if !next.isOpen {
            next = IslandState(isOpen: true, openedBy: how)
        } else if how != .hover {
            // A click or the shortcut on an Island the pointer opened: it takes the keyboard.
            next.openedBy = how
        }
        if how == .keyboard, next.selected == nil {
            next.selected = screen.rows.first?.key
        }
        if next == state {
            // Opened again as it was: what it shows is drawn again, its ages from now.
            onChange?()
        } else {
            state = next
        }
    }

    public func toggle() {
        if state.takesKeyboard {
            close()
        } else {
            open(.click)
        }
    }

    public func close() {
        guard state.isOpen else { return }
        state = IslandState()
    }

    public func pointerLeft() {
        close()
    }

    public func move(_ direction: IslandMove) {
        guard state.isOpen else { return }
        let keys = screen.rows.map(\.key)
        guard !keys.isEmpty else { return }
        let index = state.selected.flatMap { keys.firstIndex(of: $0) }
        let next =
            switch direction {
            case .up: max((index ?? 0) - 1, 0)
            case .down: min((index ?? -1) + 1, keys.count - 1)
            }
        state.selected = keys[next]
    }

    public func openSelected() {
        guard state.isOpen, let selected = state.selected else { return }
        open(selected)
    }

    public func open(_ row: IslandRow.Key) {
        guard let place = screen.rows.first(where: { $0.key == row })?.place, place.isInApp else { return }
        close()
        openPlace(place)
    }

    /// What the Studio holds changed: an open Island draws it again. A chosen row it no longer
    /// shows is let go of; from the keyboard, the first row is chosen in its place. Closed, it
    /// draws its glance again when the glance is not the one it last drew for such a change
    /// (CC-78): the count beside the notch, or whether anything waits at all.
    public func studioChanged() {
        guard state.isOpen else {
            let collapsed = screen.collapsed
            guard collapsed != glance else { return }
            glance = collapsed
            onChange?()
            return
        }
        glance = nil
        let keys = screen.rows.map(\.key)
        if let selected = state.selected, !keys.contains(selected) {
            let next = state.openedBy == .keyboard ? keys.first : nil
            if next != state.selected {
                state.selected = next
                return
            }
        }
        onChange?()
    }
}
