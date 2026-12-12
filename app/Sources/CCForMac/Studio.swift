import AppKit
import CCCoreLink
import CCForMacUI
import CCStudioModel

/// The Studio window, and what feeds it: the boards the Keychain holds a key for, each
/// board's view from the board reader, and the core's state. The window reads nothing
/// itself: the reader polls the core while the window is open, and only the core reads the
/// boards.
///
/// ``show()`` is every way in: Open CC, a reopen from Finder or the Dock, a launch with a
/// board paired, and the end of the onboarding.
@MainActor
final class AppStudio {
    let model: StudioModel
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
        let reader = core.supervisor.map { BoardViewPoller(core: $0) }
        let actions = StudioActions(
            openPage: { url in _ = NSWorkspace.shared.open(url) },
            readAgain: { board in
                guard let reader else { return }
                Task { _ = try? await reader.refresh(board.description) }
            },
            showPairing: showPairing,
            setAppearance: { [weak appearance] in appearance?.applied($0, in: .studio) })
        let model = StudioModel(links: links, appearance: appearance.store, actions: actions)
        appearance.listen(as: .studio) { [weak model] in model?.appearanceChanged() }
        self.model = model
        // The window's events go to the reader one at a time, in the order they came.
        window = CCStudioWindow(
            model: model, windows: windows,
            events: CCStudioWindow.Events(
                opened: { await reader?.windowOpened() },
                cameForward: { await reader?.windowCameForward() },
                closed: { await reader?.windowClosed() }))

        model.paired(core.boards)
        model.coreChanged(core.studioCore)
        core.boardsChanged = { [weak model] in model?.paired($0) }
        core.studioCoreChanged = { [weak model] in model?.coreChanged($0) }
        if let reader {
            Task { [weak model] in
                for await change in reader.changes {
                    switch change {
                    case .view(let view, _): model?.received(view)
                    case .removed(let board): model?.removed(board)
                    }
                }
            }
        }
    }

    /// Opens the window, or brings it forward.
    func show() {
        window.show()
    }
}
