import CCBoardView
import Foundation

// The Studio's desk for a plan's steps (CC-39): one form or editor at a time, over the Studio,
// and under it the one confirmation of the write it proposes (WriteDesk). A step that needs no
// form goes to the confirmation at once. Nothing here sends: every write is the confirmation's,
// behind Touch ID or the Mac's password.

@MainActor
public final class PlanDesk {
    /// The form or editor open over the Studio, if any.
    public private(set) var current: (any PlanSheetViewModel)?
    /// A form or editor opened: the app shows its sheet.
    public var onOpen: (@MainActor (any PlanSheetViewModel) -> Void)?
    /// It closed: the app takes its sheet down.
    public var onClose: (@MainActor (any PlanSheetViewModel) -> Void)?

    private let writes: WriteDesk
    private let reader: (any PlanReading)?
    private weak var studio: StudioModel?

    /// `writes`: the confirmation every write goes through. `reader`: the core's reads of a
    /// plan's body and of a change's preview, or nothing when the build has no core.
    public init(writes: WriteDesk, reader: (any PlanReading)?, studio: StudioModel?) {
        self.writes = writes
        self.reader = reader
        self.studio = studio
    }

    /// Opens a step: the confirmation of its write, its form, or the plan's editor. Nothing
    /// opens while another form, editor or confirmation is open.
    public func perform(_ step: PlanStep) {
        guard current == nil, writes.current == nil else { return }
        switch step {
        case .confirm(let write):
            writes.propose(write)
        case .form(let kind):
            let form = PlanForm(kind, signedIn: writes.signedIn(kind.board)) { [weak writes] write, closed in
                writes?.propose(write, closed: closed) != nil
            }
            form.onClose = { [weak self, weak form] outcome in
                guard let self, let form else { return }
                self.closed(form)
                // A new plan: its page opens, a draft, for a person to read and activate.
                if case .newPlan(let board) = kind, case .done(_, let made) = outcome, let plan = made?.plan {
                    self.studio?.open(.plan(board, plan))
                }
            }
            open(form)
        case .change(let board, let plan, let title):
            guard let reader else { return }
            let editor = PlanEditor(board: board, plan: plan, title: title, signedIn: writes.signedIn(board), reader: reader) {
                [weak writes] write, closed in
                writes?.propose(write, closed: closed) != nil
            }
            editor.onClose = { [weak self, weak editor] outcome in
                guard let self, let editor else { return }
                self.closed(editor)
            }
            open(editor)
            editor.start()
        }
    }

    private func open(_ model: any PlanSheetViewModel) {
        current = model
        onOpen?(model)
    }

    private func closed(_ model: any PlanSheetViewModel) {
        guard current === model else { return }
        current = nil
        onClose?(model)
    }
}
