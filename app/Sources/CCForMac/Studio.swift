import AppKit
import CCCoreLink
import CCForMacUI
import CCPairing
import CCStudioModel

/// The Studio window, and what feeds it: the boards the Keychain holds a key in use for,
/// each board's view and the boards the core holds from the board reader, and the core's
/// state. The window reads nothing itself: the reader polls the core while the window is
/// open, and only the core reads the boards.
///
/// ``show()`` is every way in: Open CC, a reopen from Finder or the Dock, a launch with a
/// board paired, and the end of the onboarding.
@MainActor
final class AppStudio {
    let model: StudioModel
    private let link: StudioLink
    private let window: CCStudioWindow

    /// A Studio fed by `core`, whose Pair a board… and Pair again call `showPairing`, and
    /// whose appearance is the app's one choice.
    init(
        core: CoreModel, windows: CCWindowController, appearance: AppAppearance,
        showPairing: @escaping @MainActor @Sendable () -> Void
    ) {
        guard let links = StudioLinks(base: CCAddress.base) else {
            preconditionFailure("CC's address is not a web address: \(CCAddress.base)")
        }
        let link = StudioLink(reader: core.supervisor.map { BoardViewPoller(core: $0) }, handOvers: core.supervisor?.handOvers)
        self.link = link
        let actions = link.actions(
            openPage: { url in _ = NSWorkspace.shared.open(url) },
            showPairing: showPairing,
            setAppearance: { [weak appearance] in appearance?.applied($0, in: .studio) })
        let model = StudioModel(links: links, appearance: appearance.store, actions: actions)
        appearance.listen(as: .studio) { [weak model] in model?.appearanceChanged() }
        self.model = model
        // The window's events go to the reader one at a time, in the order they came.
        window = CCStudioWindow(model: model, windows: windows, events: link.events)

        // The boards with a key in use: those the core is handed, and reads.
        model.paired(core.boardsInUse)
        model.coreChanged(core.studioCore)
        core.boardsInUseChanged = { [weak model] in model?.paired($0) }
        core.studioCoreChanged = { [weak model] in model?.coreChanged($0) }
        link.feed(model)
    }

    /// Opens the window, or brings it forward.
    func show() {
        window.show()
    }
}
