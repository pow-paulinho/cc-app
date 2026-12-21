import AppKit
import CCCoreLink
import CCForMacUI
import CCPairing
import CCStudioModel

/// The Studio window, and what feeds it: the boards the Keychain holds a key in use for,
/// each board's view and the boards the core holds from the board reader, and the core's
/// state. The window reads nothing itself: the reader polls the core while the window is
/// open, and while it is not, for CC's menu, which shows the same model; only the core
/// reads the boards.
///
/// ``show()`` is every way in: Open CC, a reopen from Finder or the Dock, a launch with a
/// board paired, and the end of the onboarding.
@MainActor
final class AppStudio {
    let model: StudioModel
    private let link: StudioLink
    private let window: CCStudioWindow

    /// A Studio fed by `core`, whose Pair a board… and Pair again call `showPairing`, whose
    /// This Mac card's Notifications… calls `showNotifications`, and whose appearance is the
    /// app's one choice.
    init(
        core: CoreModel, windows: CCWindowController, appearance: AppAppearance,
        showPairing: @escaping @MainActor @Sendable () -> Void,
        showNotifications: @escaping @MainActor @Sendable () -> Void
    ) {
        guard let links = StudioLinks(base: CCAddress.base) else {
            preconditionFailure("CC's address is not a web address: \(CCAddress.base)")
        }
        let link = StudioLink(reader: core.supervisor.map { BoardViewPoller(core: $0) }, handOvers: core.supervisor?.handOvers)
        self.link = link
        // Every place opens here: a console link in the browser, any other in this window.
        let inApp = InAppPlaces()
        let actions = link.actions(
            open: { place in
                if case .console(let console) = place {
                    ConsolePage.open(console, on: links)
                } else {
                    inApp.show?(place)
                }
            },
            showPairing: showPairing,
            setAppearance: { [weak appearance] in appearance?.applied($0, in: .studio) },
            showNotifications: showNotifications)
        let model = StudioModel(links: links, appearance: appearance.store, actions: actions)
        appearance.listen(as: .studio) { [weak model] in model?.appearanceChanged() }
        self.model = model
        // The window's events go to the reader one at a time, in the order they came.
        let window = CCStudioWindow(model: model, windows: windows, events: link.events)
        self.window = window
        // A room, or a page over its board's room: the window comes forward at it.
        inApp.show = { [weak model, weak window] place in
            model?.open(place)
            window?.show()
        }

        // The boards with a key in use: those the core is handed, and reads.
        model.paired(core.boardsInUse)
        model.coreChanged(core.studioCore)
        core.boardsInUseChanged = { [weak model] in model?.paired($0) }
        core.studioCoreChanged = { [weak model] in model?.coreChanged($0) }
        link.feed(model)
        // CC's menu shows every board whenever the app runs: the poll follows from launch,
        // and the core keeps each board current from its events feed while no window is open.
        if let reader = link.reader { Task { await reader.follow(true) } }
    }

    /// Opens a place through the Studio's own action, as its rows do: the menu's rows come
    /// here, and the Studio comes forward at the place's page.
    func open(_ place: Place) {
        model.actions.open(place)
    }

    /// Opens the window, or brings it forward.
    func show() {
        window.show()
    }
}

/// Where the Studio's action sends a place inside the app: set once the window exists.
@MainActor
private final class InAppPlaces {
    var show: ((Place) -> Void)?
}
