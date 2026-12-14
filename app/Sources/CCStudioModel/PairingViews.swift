import Foundation

/// One pairing, shown in more than one view at a time: the menu's pairing window and the
/// onboarding's pair step show the app's one flow, so a pairing started in either shows in
/// both. A view takes its model's one `onChange` for itself, so each view gets a model of
/// its own from here, which hands every press and keystroke to the flow and hears each of
/// its changes.
@MainActor
public final class PairingViews {
    /// The flow every view shows.
    public let flow: any PairingViewModel
    private var views: [WeakView] = []
    private var listeners: [@MainActor () -> Void] = []
    /// How many times the flow has changed, and the last announcement said, with the change
    /// it was said for: each view sees the flow's announcement change, and a person hears it
    /// once.
    private var changes = 0
    private var said: (text: String, change: Int)?

    /// Views of `flow`, which from now on tells this, and only this, of its changes.
    public init(_ flow: any PairingViewModel) {
        self.flow = flow
        flow.onChange = { [weak self] in self?.changed() }
    }

    /// A model for one more view of the flow, which the view may keep for as long as it is
    /// drawn, and which keeps these views while it is kept. `leavingOut` names what that
    /// view does not offer: those buttons are not drawn, and pressing them does nothing.
    public func view(leavingOut: Set<PairingOperation> = []) -> any PairingViewModel {
        let view = FlowView(views: self, leavingOut: leavingOut)
        views.removeAll { $0.view == nil }
        views.append(WeakView(view: view))
        return view
    }

    /// Hears every change of the flow, after its views have: the app's, which hands the
    /// pairing's phase to the onboarding.
    public func listen(_ listener: @escaping @MainActor () -> Void) {
        listeners.append(listener)
    }

    /// How many views of the flow are drawn now.
    public var count: Int {
        views.filter { $0.view != nil }.count
    }

    /// Says `text` through `post`, unless a view of the flow said it for this change already.
    fileprivate func announce(_ text: String?, asAlert: Bool, through post: @MainActor (_ text: String, _ asAlert: Bool) -> Void) {
        guard let text, !text.isEmpty else { return }
        if let said, said.text == text, said.change == changes { return }
        said = (text, changes)
        post(text, asAlert)
    }

    private func changed() {
        changes += 1
        views.removeAll { $0.view == nil }
        for view in views.compactMap(\.view) {
            view.onChange?()
        }
        for listener in listeners {
            listener()
        }
    }
}

/// A view's own model of the flow: the flow's screen, without what the view leaves out.
@MainActor
private final class FlowView: PairingViewModel {
    /// The views it is one of, which tell it of the flow's changes for as long as it is kept.
    let views: PairingViews
    let leavingOut: Set<PairingOperation>
    var onChange: (@MainActor () -> Void)?

    init(views: PairingViews, leavingOut: Set<PairingOperation>) {
        self.views = views
        self.leavingOut = leavingOut
    }

    var flow: any PairingViewModel { views.flow }

    var screen: PairingScreen {
        let screen = flow.screen
        guard screen.actions.contains(where: { leavingOut.contains($0.operation) }) else { return screen }
        return PairingScreen(
            title: screen.title, lede: screen.lede, notices: screen.notices, field: screen.field, code: screen.code,
            progress: screen.progress, actions: screen.actions.filter { !leavingOut.contains($0.operation) },
            announcement: screen.announcement)
    }

    var boardText: String {
        get { flow.boardText }
        set { flow.boardText = newValue }
    }

    func perform(_ operation: PairingOperation) {
        guard !leavingOut.contains(operation) else { return }
        flow.perform(operation)
    }

    func announce(_ text: String?, asAlert: Bool, through post: @MainActor (_ text: String, _ asAlert: Bool) -> Void) {
        views.announce(text, asAlert: asAlert, through: post)
    }
}

/// A view of the flow, held only while something else holds it: its window.
@MainActor
private struct WeakView {
    weak var view: FlowView?
}
