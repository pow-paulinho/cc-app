import CCBoardView
import Foundation

// A plan's editor (CC-39): the plan's body read whole from the board (plan.body), changed by
// the person field by field, then what the change does, as the board previews it, before
// anything is sent: each change to the plan, and each task it touches with the board's
// choices and its default. Apply proposes the change, with the person's choices, to the
// confirmation sheet. The editor writes no text of the plan: what it sends is what the person
// typed, each line with the spaces at its ends dropped, as the board reads it.

/// Reads for the editor through the core: a plan's body, and what a change would do.
public protocol PlanReading: Sendable {
    func body(board: BoardName, plan: String) async -> PlanBodyRead.Answer
    func preview(board: BoardName, action: BoardPreview.Action, fields: BoardPreview.Fields) async -> BoardPreview.Answer
}

/// A plan's body as the person edits it: each list a text, one line each.
public struct PlanDraft: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public var key: String?
        public var text: String
        public var consumer: String?

        public init(key: String? = nil, text: String = "", consumer: String? = nil) {
            self.key = key
            self.text = text
            self.consumer = consumer
        }
    }

    public struct Phase: Equatable, Sendable {
        public var key: String?
        public var title: String
        public var goal: String
        public var exit: String
        public var notYet: String
        public var items: [Item]

        public init(key: String? = nil, title: String = "", goal: String = "", exit: String = "", notYet: String = "", items: [Item] = []) {
            self.key = key
            self.title = title
            self.goal = goal
            self.exit = exit
            self.notYet = notYet
            self.items = items
        }
    }

    public var title: String
    public var goal: String
    public var enforce: Bool
    public var notYet: String
    public var phases: [Phase]

    public init(title: String, goal: String = "", enforce: Bool = false, notYet: String = "", phases: [Phase] = []) {
        self.title = title
        self.goal = goal
        self.enforce = enforce
        self.notYet = notYet
        self.phases = phases
    }

    /// The draft of a body the board holds.
    public init(title: String, body: PlanBody) {
        self.init(
            title: title, goal: body.goal ?? "", enforce: body.stageGate == .enforce, notYet: body.notYet.joined(separator: "\n"),
            phases: body.phases.map { phase in
                Phase(
                    key: phase.key, title: phase.title, goal: phase.goal ?? "", exit: phase.exit.joined(separator: "\n"),
                    notYet: phase.notYet.joined(separator: "\n"),
                    items: phase.items.map { Item(key: $0.key, text: $0.text, consumer: $0.consumer) })
            })
    }

    /// The body the board takes: what the person typed, each line's ends trimmed, empty lines dropped.
    public var body: PlanBody {
        let goal = PlanText.trimmed(goal)
        return PlanBody(
            goal: goal.isEmpty ? nil : goal, stageGate: enforce ? .enforce : .advise, notYet: PlanText.lines(notYet),
            phases: phases.map { phase in
                let goal = PlanText.trimmed(phase.goal)
                return PlanBody.Phase(
                    key: phase.key, title: PlanText.trimmed(phase.title), goal: goal.isEmpty ? nil : goal, exit: PlanText.lines(phase.exit),
                    notYet: PlanText.lines(phase.notYet),
                    items: phase.items.map { PlanBody.Item(key: $0.key, text: PlanText.trimmed($0.text), consumer: $0.consumer) })
            })
    }
}

/// One plan's editor, from its read to the write it proposes.
@MainActor
public final class PlanEditor: PlanSheetViewModel {
    public enum Stage: Equatable, Sendable {
        /// The plan's body is being read.
        case reading
        /// It could not be read, or cannot be changed here: why.
        case unreadable(String)
        case editing
        /// The board is asked what the change does.
        case reviewing
        /// What the change does, and the tasks it touches.
        case preview(BoardPreview.Answer)
        /// The confirmation sheet is over the editor.
        case confirming(BoardPreview.Answer)
    }

    public let board: BoardName
    public let plan: String
    /// The plan's title, as the page read it, until the body is read.
    public let pageTitle: String
    public let signedIn: Bool
    public private(set) var stage: Stage = .reading {
        didSet { if stage != oldValue { onChange?() } }
    }
    public private(set) var draft = PlanDraft(title: "")
    /// Why, kept on the revision and on any task it cancels.
    public private(set) var note = ""
    /// The revision the body was read at, which the change is made against.
    public private(set) var rev = 0
    public private(set) var state: BoardView.PlanState = .draft
    /// What the person chose for each task the change touches, by task: a consequence, and
    /// the item a move goes to.
    public private(set) var choices: [String: PlanDecision] = [:]
    /// A line on what the last preview or write came to, when it sent the person back to the fields.
    public private(set) var status: WriteSheetStatus?
    /// The person pressed Review once: an empty field that needs words says so from now on.
    public private(set) var tried = false
    public var onChange: (@MainActor () -> Void)?
    /// Called once, as the editor closes: with the outcome of its write, when one ended done.
    public var onClose: (@MainActor (WriteOutcome?) -> Void)?

    private let reader: any PlanReading
    private let propose: @MainActor (ProposedWrite, @escaping @MainActor (WriteOutcome?) -> Void) -> Bool
    private var closed = false

    public init(
        board: BoardName, plan: String, title: String, signedIn: Bool, reader: any PlanReading,
        propose: @escaping @MainActor (ProposedWrite, @escaping @MainActor (WriteOutcome?) -> Void) -> Bool
    ) {
        self.board = board
        self.plan = plan
        pageTitle = title
        self.signedIn = signedIn
        self.reader = reader
        self.propose = propose
    }

    /// Reads the plan's body: the editor opens on it.
    public func start() {
        stage = .reading
        let reader = reader
        let board = board
        let plan = plan
        Task { [weak self] in
            let answer = await reader.body(board: board, plan: plan)
            self?.read(answer)
        }
    }

    /// The editor held at a body, for the catalog and the tests.
    public func hold(_ answer: PlanBodyRead.Answer) {
        read(answer)
    }

    func read(_ answer: PlanBodyRead.Answer) {
        guard stage == .reading || stage.isUnreadable else { return }
        guard answer.status == .content, let body = answer.body, let rev = answer.rev, let state = answer.state else {
            stage = .unreadable(answer.message ?? "\(board) answered in a way CC cannot read.")
            return
        }
        if state == .closed {
            stage = .unreadable("\(plan) is closed: a closed plan is history and does not change.")
            return
        }
        draft = PlanDraft(title: answer.title ?? pageTitle, body: body)
        self.rev = rev
        self.state = state
        stage = .editing
    }

    /// Whether the change is a person's: an active plan's is.
    public var isPerson: Bool { state == .active }

    public var screen: PlanSheetScreen { PlanEditorPresenter.screen(self) }

    // MARK: The fields

    public func set(_ field: String, to value: String) {
        if case .preview = stage {
            setChoice(field, to: value)
            return
        }
        guard stage == .editing else { return }
        let parts = field.split(separator: ".").map(String.init)
        var draft = draft
        switch parts.first {
        case "title": draft.title = value
        case "goal": draft.goal = value
        case "enforce": draft.enforce = value == "on"
        case "not_yet": draft.notYet = value
        case "note":
            guard note != value else { return }
            note = value
            changed()
            return
        case "phase":
            guard parts.count >= 3, let index = Int(parts[1]), draft.phases.indices.contains(index) else { return }
            switch parts[2] {
            case "title": draft.phases[index].title = value
            case "goal": draft.phases[index].goal = value
            case "exit": draft.phases[index].exit = value
            case "not_yet": draft.phases[index].notYet = value
            case "item":
                guard parts.count == 4, let item = Int(parts[3]), draft.phases[index].items.indices.contains(item) else { return }
                draft.phases[index].items[item].text = value
            default: return
            }
        default: return
        }
        guard draft != self.draft else { return }
        self.draft = draft
        changed()
    }

    private func setChoice(_ field: String, to value: String) {
        let parts = field.split(separator: ".").map(String.init)
        guard parts.count == 3, parts[0] == "impact", var decision = choices[parts[1]] else { return }
        switch parts[2] {
        case "do":
            guard let consequence = PageView.Impact.Consequence(rawValue: value) else { return }
            decision.consequence = consequence
            decision.to = consequence == .move ? (decision.to ?? PlanEditorPresenter.moveTargets(self).first?.key) : nil
        case "to":
            decision.to = value
        default: return
        }
        guard choices[parts[1]] != decision else { return }
        choices[parts[1]] = decision
        onChange?()
    }

    private func changed() {
        status = nil
        onChange?()
    }

    public func perform(_ action: PlanSheetAction) {
        switch action {
        case .review: review()
        case .apply: apply()
        case .backToEditing:
            guard case .preview = stage else { return }
            stage = .editing
        case .readAgain:
            guard stage.isUnreadable else { return }
            start()
        case .submit: return
        default: edit(action)
        }
    }

    private func edit(_ action: PlanSheetAction) {
        guard stage == .editing else { return }
        var draft = draft
        switch action {
        case .addPhase:
            draft.phases.append(PlanDraft.Phase(items: [PlanDraft.Item()]))
        case .removePhase(let index):
            guard draft.phases.indices.contains(index) else { return }
            draft.phases.remove(at: index)
        case .addItem(let phase):
            guard draft.phases.indices.contains(phase) else { return }
            draft.phases[phase].items.append(PlanDraft.Item())
        case .removeItem(let phase, let item):
            guard draft.phases.indices.contains(phase), draft.phases[phase].items.indices.contains(item) else { return }
            draft.phases[phase].items.remove(at: item)
        case .moveItem(let phase, let item, let by):
            guard draft.phases.indices.contains(phase), draft.phases[phase].items.indices.contains(item), by != 0 else { return }
            let moved = draft.phases[phase].items[item]
            let to = item + by
            if draft.phases[phase].items.indices.contains(to) {
                draft.phases[phase].items.swapAt(item, to)
            } else if to < 0, phase > 0 {
                // Past the top of its phase: to the end of the phase before.
                draft.phases[phase].items.remove(at: item)
                draft.phases[phase - 1].items.append(moved)
            } else if to >= draft.phases[phase].items.count, phase + 1 < draft.phases.count {
                // Past the bottom: to the top of the phase after.
                draft.phases[phase].items.remove(at: item)
                draft.phases[phase + 1].items.insert(moved, at: 0)
            } else {
                return
            }
        default:
            return
        }
        self.draft = draft
        changed()
    }

    // MARK: What it does, then the write

    private func review() {
        guard stage == .editing else { return }
        tried = true
        guard PlanEditorPresenter.problems(self).isEmpty, !isPerson || signedIn else {
            onChange?()
            return
        }
        status = nil
        stage = .reviewing
        let reader = reader
        let board = board
        let action: BoardPreview.Action = isPerson ? .planChangePerson : .planChange
        let fields = BoardPreview.Fields(plan: plan, baseRev: rev, title: PlanText.trimmed(draft.title), body: draft.body)
        Task { [weak self] in
            let answer = await reader.preview(board: board, action: action, fields: fields)
            self?.previewed(answer)
        }
    }

    /// The editor held at a preview, for the catalog and the tests.
    public func holdPreview(_ answer: BoardPreview.Answer) {
        stage = .reviewing
        previewed(answer)
    }

    func previewed(_ answer: BoardPreview.Answer) {
        guard stage == .reviewing else { return }
        switch answer.status {
        case .preview:
            choices = Dictionary(
                uniqueKeysWithValues: (answer.impact?.rows ?? []).map { row in
                    (row.taskId, PlanDecision(task: row.taskId, consequence: row.default, to: row.default == .move ? PlanEditorPresenter.moveTargets(self).first?.key : nil))
                })
            stage = .preview(answer)
        case .unchanged:
            status = WriteSheetStatus(tone: .neutral, text: "\(plan) already reads like this: there is nothing to apply.", detail: nil)
            stage = .editing
        case .refused:
            status = WriteSheetStatus(tone: .danger, text: "\(board) refused it, in its words:", detail: answer.message ?? "")
            stage = .editing
        case .failed:
            status = WriteSheetStatus(
                tone: answer.sent == true ? .warning : .danger, text: "The board's preview did not come back, so nothing was applied.",
                detail: answer.message)
            stage = .editing
        }
    }

    private func apply() {
        guard case .preview(let answer) = stage, let write = PlanEditorPresenter.write(self, preview: answer) else { return }
        let opened = propose(ProposedWrite(board: board, plan: write)) { [weak self] outcome in
            self?.ended(outcome, preview: answer)
        }
        guard opened else { return }
        stage = .confirming(answer)
    }

    private func ended(_ outcome: WriteOutcome?, preview: BoardPreview.Answer) {
        switch outcome {
        // CC-41's two are an owner's administration's, never a plan's: done as far as this goes.
        // CC-62: and cycle's end is a move's, never a plan's.
        case .done, .changed, .made, .ran:
            close(outcome)
        case nil:
            // Cancelled: back to what the change does.
            stage = .preview(preview)
        case .refused(_, let message, _):
            status = WriteSheetStatus(tone: .danger, text: "\(board) refused it, in its words:", detail: message)
            stage = .editing
        case .failed(let message, let sent):
            status = WriteSheetStatus(
                tone: sent ? .warning : .danger, text: sent ? "No answer came back that CC can read." : "Nothing was sent.", detail: message)
            stage = .editing
        }
    }

    public func cancel() {
        switch stage {
        case .reviewing, .confirming: return
        default: close(nil)
        }
    }

    private func close(_ outcome: WriteOutcome?) {
        guard !closed else { return }
        closed = true
        onClose?(outcome)
    }
}

extension PlanEditor.Stage {
    var isUnreadable: Bool {
        if case .unreadable = self { return true }
        return false
    }
}
