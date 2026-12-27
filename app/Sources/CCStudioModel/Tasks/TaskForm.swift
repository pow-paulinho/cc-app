import CCBoardView
import Foundation

// A form of CC-38 at work: what a person entered, what the board said, and the write it
// proposes. It sends nothing itself: its write goes to CC-29's desk, which shows the
// confirmation sheet, asks for Touch ID or the Mac's password, and sends it once. The form
// stays open under the sheet and learns how it ended as the sheet closes: done, it closes
// (or, for a draft, offers it); refused, it shows the board's words, under the fields they
// are about; cancelled, it is as it was.

/// What a form's view draws, and what its controls do: the app's ``TaskForm``, or a
/// catalog fixture held in one state.
@MainActor
public protocol TaskFormViewModel: AnyObject {
    var screen: TaskFormScreen { get }
    /// A text, paragraph or lines field changed.
    func edit(_ field: TaskFormFieldID, _ text: String)
    /// An option chosen: one of a choice, or one turned on or off of several.
    func choose(_ field: TaskFormFieldID, _ option: String)
    /// How the task touches a zone: nil, not at all.
    func setZone(_ zone: String, _ mode: BoardView.Mode?)
    /// The draft's answer for a field, chosen.
    func use(_ field: TaskFormFieldID)
    /// The form's write, to the confirmation sheet.
    func submit()
    /// The form's second write: the board's draft.
    func extra()
    /// Cancel, or Escape: closes the form, and nothing is sent.
    func cancel()
    var onChange: (@MainActor () -> Void)? { get set }
}

/// One form: its values, the board's last words, and the write it proposes.
@MainActor
public final class TaskForm: TaskFormViewModel {
    /// Proposes a write to CC-29's desk: false when the desk holds another. `closed` is
    /// called as its sheet closes, with how it ended, or nil when nothing was sent.
    public typealias Propose = @MainActor (ProposedWrite, @escaping @MainActor (WriteOutcome?) -> Void) -> Bool

    public let kind: TaskFormKind
    public var onChange: (@MainActor () -> Void)?
    /// Called once, as the form closes: with the outcome of the write that closed it, or nil
    /// when it was cancelled.
    public var onClose: (@MainActor (WriteOutcome?) -> Void)?

    /// What the form knows of the board: the task's page, the zone map, who paired the Mac.
    public struct Context: Sendable {
        public var task: PageView.TaskPage?
        public var zones: [BoardView.Zone]
        /// The board's map left zones out of the view: the form says it shows what was read.
        public var zonesLeftOut: Int
        public var pairer: String?

        public init(task: PageView.TaskPage? = nil, zones: [BoardView.Zone] = [], zonesLeftOut: Int = 0, pairer: String? = nil) {
            self.task = task
            self.zones = zones
            self.zonesLeftOut = zonesLeftOut
            self.pairer = pairer
        }

        /// What the Studio's state holds for a form of `kind`.
        public init(_ kind: TaskFormKind, state: StudioState) {
            let board = kind.board
            var task: PageView.TaskPage?
            switch kind {
            case .scope(_, let id), .askForAccess(_, let id): task = state.read(.task(board, id))?.task
            case .newTask, .fileTask: task = nil
            }
            let zones = state.views[board]?.view.zones
            self.init(task: task, zones: zones?.rows ?? [], zonesLeftOut: zones?.leftOut ?? 0, pairer: state.pairer(of: board))
        }
    }

    /// What a person entered.
    struct Values: Equatable {
        var title = ""
        var goal = ""
        var nonGoals = ""
        var criteria = ""
        var zones: [String: BoardView.Mode] = [:]
        var mode: BoardWrite.TaskMode = .standard
        var topics: [String] = []
        var priority: BoardView.Priority = .noPriority
        var qualityGate = "none"
        var zone: String?
        var accessMode: BoardView.Mode = .write
        var reason = ""
        var alternative = ""
    }

    private let context: Context
    private let propose: Propose
    /// What the form opened with: a scope sends only what changed from it.
    private let initial: Values
    private var values: Values {
        didSet { if values != oldValue { onChange?() } }
    }
    private var errors: [TaskFormFieldID: String] = [:]
    private var notice: TaskFormNotice?
    /// The draft the form offers: the board's auto-triage, then the interview's.
    private var draft: BoardWrite.Draft?
    private var draftNotice: TaskFormNotice?
    private var busy = false
    private var closed = false

    public init(_ kind: TaskFormKind, context: Context, propose: @escaping Propose) {
        self.kind = kind
        self.context = context
        self.propose = propose
        var values = Values()
        if case .askForAccess = kind, let task = context.task {
            // The first zone the task declared, as it declared it; the reason from its spec,
            // attributed, as the console words it (TaskZoneApproval.vue, reasonFromSpec).
            if let declared = task.zones.rows.first {
                values.zone = declared.id
                values.accessMode = declared.mode
            }
            values.reason = Self.reasonFromSpec(task, zone: values.zone, zones: context.zones)
        }
        if case .scope = kind, let task = context.task {
            values.goal = task.goal ?? ""
            values.nonGoals = task.nonGoals ?? ""
            values.criteria = task.criteria.rows.map(\.text).joined(separator: "\n")
            values.zones = Dictionary(task.zones.rows.map { ($0.id, $0.mode) }, uniquingKeysWith: { first, _ in first })
            values.mode = task.scope?.mode ?? .standard
            values.topics = task.topics.rows
            values.priority = task.priority
            values.qualityGate = task.qualityGate ?? "none"
            draft = task.scope?.draft
            if draft != nil { draftNotice = TaskFormNotice(tone: .neutral, text: TaskFormText.autoTriage) }
        }
        self.values = values
        initial = values
    }

    /// The reason an access request gives from the task's spec, said as where it came from.
    static func reasonFromSpec(_ task: PageView.TaskPage, zone: String?, zones: [BoardView.Zone]) -> String {
        guard let zone else { return "" }
        let name = zones.first { $0.id == zone }?.name ?? zone
        let goal = (task.goal ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return goal.isEmpty
            ? "\(task.id) declared \(name) at scoping, and the work cannot proceed without it."
            : "\(task.id) declared \(name) at scoping. From its spec: \(goal)"
    }

    // MARK: - What the form shows

    public var screen: TaskFormScreen {
        let board = kind.board
        let title: String
        var eyebrow = board.description
        var lede: String?
        var fields: [TaskFormField] = []
        var footer: String?
        let submit: String
        var extra: TaskFormButton?
        switch kind {
        case .newTask:
            title = TaskFormText.newTitle
            fields = [
                field(.title, label: TaskFormText.need, hint: TaskFormText.needHint, input: .text(values.title, placeholder: TaskFormText.needPlaceholder))
            ]
            footer = "asking as \(context.pairer ?? "unknown"): " + (context.pairer == nil
                ? "CC does not know the address of whoever paired this Mac, so the board records the task as asked by \u{201C}unknown\u{201D}."
                : "who paired this Mac with \(board).")
            submit = TaskFormText.addToTriage
        case .fileTask(_, let plan, let item, let text, let stale):
            title = stale ? "File the difference" : "File a task"
            eyebrow = "\(board) · \(plan)#\(item)"
            lede = stale
                ? "\(plan)#\(item) changed since its work was done: the task files the difference, and the item waits on it. It lands in Triage."
                : "The task is filed on \(plan)#\(item), and lands in Triage unscoped."
            fields = [
                field(
                    .title, label: "Title", hint: "Leave it empty and the board names the task after the item.",
                    input: .text(values.title, placeholder: text))
            ]
            footer = "The board records whoever paired this Mac as asking" + (context.pairer.map { ": \($0)." } ?? ".")
            submit = "File it"
        case .scope(_, let id):
            title = context.task?.state == "Todo" ? "Edit the spec of \(id)" : "Scope \(id)"
            eyebrow = "\(board) · \(id)"
            lede = "The four answers before the gate. Only what you change is sent, and \(board) says whether the gate takes it."
            fields = scopeFields()
            submit = "Save"
            extra = TaskFormButton(
                text: "Draft from the title…", voiceOver: "Ask \(board) to draft the four answers from the title",
                isEnabled: !busy && !(context.task?.title ?? "").isEmpty)
        case .askForAccess(_, let id):
            title = "Ask for access"
            eyebrow = "\(board) · \(id)"
            lede = "The zone's owner decides it on \(board). CC asks; it does not decide."
            fields = accessFields()
            footer = "The board records whoever paired this Mac as asking" + (context.pairer.map { ": \($0)." } ?? ".")
            submit = "Ask"
        }
        let shown = notice ?? draftNotice
        return TaskFormScreen(
            title: title, eyebrow: eyebrow, lede: lede, notice: shown, fields: fields, footer: footer,
            submit: TaskFormButton(text: submit, isEnabled: !busy), extra: extra, cancel: "Cancel", isBusy: busy,
            voiceOver: shown.map { ([$0.text] + $0.detail).joined(separator: " ") } ?? "")
    }

    private func field(
        _ id: TaskFormFieldID, label: String, hint: String? = nil, input: TaskFormField.Input, suggestion: TaskFormSuggestion? = nil
    ) -> TaskFormField {
        TaskFormField(id: id, label: label, hint: hint, error: errors[id], input: input, suggestion: suggestion)
    }

    private func scopeFields() -> [TaskFormField] {
        let cut = Set(context.task?.scope?.cut ?? [])
        func shownOr(_ id: TaskFormFieldID, _ part: PageView.TaskScope.Field, _ input: TaskFormField.Input) -> TaskFormField.Input {
            cut.contains(part) ? .readOnly(Self.readOnly(part, task: context.task)) : input
        }
        func suggest(_ text: String?, _ differs: Bool) -> TaskFormSuggestion? {
            guard let text, !text.isEmpty, differs else { return nil }
            return TaskFormSuggestion(text: "Suggested: \(text)", use: "Use", voiceOver: "Suggested: \(text). Use it")
        }
        let zoneHint = context.zones.isEmpty && values.zones.isEmpty ? TaskFormText.noZoneMap : TaskFormText.zonesHint
        let more = context.zonesLeftOut > 0 ? " \(context.zonesLeftOut) more zones of the map are not listed here." : ""
        let draftZones = draft.map { $0.affectedZones.map { "\($0.id) (\($0.mode.rawValue))\($0.why.map { ": \($0)" } ?? "")" } }
        let draftCriteria = draft?.acceptanceCriteria ?? []
        return [
            field(
                .goal, label: TaskFormText.goal,
                input: shownOr(.goal, .goal, .paragraph(values.goal, placeholder: TaskFormText.goalPlaceholder)),
                suggestion: cut.contains(.goal) ? nil : suggest(draft?.goal, draft?.goal != values.goal.trimmed)),
            field(
                .nonGoals, label: TaskFormText.nonGoals, hint: TaskFormText.nonGoalsHint,
                input: shownOr(.nonGoals, .nonGoals, .paragraph(values.nonGoals, placeholder: TaskFormText.nonGoalsPlaceholder)),
                suggestion: cut.contains(.nonGoals) ? nil : suggest(draft?.nonGoals, draft?.nonGoals != values.nonGoals.trimmed)),
            field(
                .criteria, label: TaskFormText.criteria, hint: "One a line: Option-Return starts the next.",
                input: shownOr(.criteria, .acceptanceCriteria, .lines(values.criteria, placeholder: TaskFormText.criteriaPlaceholder)),
                suggestion: cut.contains(.acceptanceCriteria)
                    ? nil : suggest(draftCriteria.joined(separator: "; "), draftCriteria != Self.lines(values.criteria))),
            field(
                .zones, label: TaskFormText.zones, hint: zoneHint + more,
                input: shownOr(.zones, .affectedZones, .zones(zoneRows())),
                suggestion: cut.contains(.affectedZones)
                    ? nil
                    : suggest(
                        draftZones.map { $0.isEmpty ? "None" : $0.joined(separator: "; ") },
                        draft.map { draftZoneMap($0) != values.zones } ?? false)),
            field(
                .mode, label: TaskFormText.mode, hint: values.mode == .spike ? TaskFormText.spikeHint : TaskFormText.ordinaryHint,
                input: .choice([
                    TaskFormOption(id: BoardWrite.TaskMode.standard.rawValue, text: TaskFormText.ordinary, isChosen: values.mode == .standard),
                    TaskFormOption(id: BoardWrite.TaskMode.spike.rawValue, text: TaskFormText.spike, isChosen: values.mode == .spike),
                ])),
            field(
                .topics, label: TaskFormText.topics, hint: TaskFormText.topicsHint,
                input: shownOr(.topics, .topics, .several(topicOptions())),
                suggestion: cut.contains(.topics)
                    ? nil : suggest(draft.map { $0.topics.joined(separator: ", ") }, draft.map { !$0.topics.isEmpty && $0.topics != values.topics } ?? false)),
            field(
                .priority, label: TaskFormText.priority,
                input: .choice(
                    BoardView.Priority.allCases.map {
                        TaskFormOption(id: $0.rawValue, text: TaskFormText.label($0), isChosen: values.priority == $0)
                    }),
                suggestion: suggest(draft?.priority.map(TaskFormText.label), draft?.priority.map { $0 != values.priority } ?? false)),
            field(
                .qualityGate, label: TaskFormText.qualityGate, hint: TaskFormText.qualityGateHint,
                input: shownOr(
                    .qualityGate, .qualityGate,
                    .choice(
                        Self.withCurrent(TaskFormText.gateChoices, values.qualityGate).map {
                            TaskFormOption(id: $0, text: $0, isChosen: values.qualityGate == $0)
                        })),
                suggestion: cut.contains(.qualityGate) ? nil : suggest(draft?.qualityGate, draft?.qualityGate != values.qualityGate)),
        ]
    }

    private func accessFields() -> [TaskFormField] {
        let declared = context.task?.zones.rows ?? []
        var ids = declared.map(\.id)
        for zone in context.zones where !ids.contains(zone.id) { ids.append(zone.id) }
        if let chosen = values.zone, !ids.contains(chosen) { ids.append(chosen) }
        let options = ids.map { id in
            let name = context.zones.first { $0.id == id }?.name
            let declaredMode = declared.first { $0.id == id }?.mode
            return TaskFormOption(
                id: id, text: name.map { "\($0) (\(id))" } ?? id,
                hint: declaredMode.map { "Declared at scoping, \($0.rawValue)." }, isChosen: values.zone == id)
        }
        return [
            field(
                .zone, label: "Which zone?",
                hint: options.isEmpty ? "The board view holds no zone map, so there is no zone to ask for." : nil,
                input: .choice(options)),
            field(
                .accessMode, label: "Read or write?",
                input: .choice(
                    BoardView.Mode.allCases.map {
                        TaskFormOption(id: $0.rawValue, text: $0 == .read ? "Read" : "Write", isChosen: values.accessMode == $0)
                    })),
            field(
                .reason, label: "Why does the work need it?", hint: "The zone's owner reads it to decide.",
                input: .paragraph(values.reason, placeholder: "The work cannot proceed without it, because…")),
            field(
                .alternative, label: TaskFormText.alternative,
                input: .paragraph(values.alternative, placeholder: TaskFormText.alternativePlaceholder)),
        ]
    }

    private func zoneRows() -> [TaskFormZone] {
        var rows = context.zones.map { zone in
            TaskFormZone(id: zone.id, name: "\(zone.name) (\(zone.id))", detail: "\(zone.risk.rawValue.uppercasedFirst) risk", mode: values.zones[zone.id])
        }
        // Declared zones the map the app read does not hold: the board says what it makes of them.
        let known = Set(context.zones.map(\.id))
        let others = Set(values.zones.keys).union(draft?.affectedZones.map(\.id) ?? []).subtracting(known)
        rows += others.sorted().map { TaskFormZone(id: $0, name: $0, detail: "Not in the map CC read", mode: values.zones[$0]) }
        return rows
    }

    private func topicOptions() -> [TaskFormOption] {
        var names = TaskFormText.topicChoices
        for topic in values.topics + (draft?.topics ?? []) where !names.contains(topic) { names.append(topic) }
        return names.map { TaskFormOption(id: $0, text: $0, isChosen: values.topics.contains($0)) }
    }

    private func draftZoneMap(_ draft: BoardWrite.Draft) -> [String: BoardView.Mode] {
        Dictionary(draft.affectedZones.map { ($0.id, $0.mode) }, uniquingKeysWith: { first, _ in first })
    }

    static func withCurrent(_ choices: [String], _ current: String) -> [String] {
        choices.contains(current) || current.isEmpty ? choices : choices + [current]
    }

    static func lines(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: true).map { String($0).trimmed }.filter { !$0.isEmpty }
    }

    /// What a field the page could not show whole says in its place.
    static func readOnly(_ part: PageView.TaskScope.Field, task: PageView.TaskPage?) -> String {
        let shown: String? =
            switch part {
            case .goal: task?.goal
            case .nonGoals: task?.nonGoals
            case .acceptanceCriteria: task.map { $0.criteria.rows.map(\.text).joined(separator: "\n") }
            case .affectedZones: task.map { $0.zones.rows.map { "\($0.id) (\($0.mode.rawValue))" }.joined(separator: ", ") }
            case .topics: task.map { $0.topics.rows.joined(separator: ", ") }
            case .qualityGate: task?.qualityGate
            }
        let why = "The board holds more of this than CC can show, so the form leaves it as it is: change it in the console."
        guard let shown, !shown.isEmpty else { return why }
        return "\(shown)\n\(why)"
    }

    // MARK: - What the controls do

    public func edit(_ field: TaskFormFieldID, _ text: String) {
        guard !busy else { return }
        errors[field] = nil
        switch field {
        case .title: values.title = text
        case .goal: values.goal = text
        case .nonGoals: values.nonGoals = text
        case .criteria: values.criteria = text
        case .reason: values.reason = text
        case .alternative: values.alternative = text
        case .zones, .mode, .topics, .priority, .qualityGate, .zone, .accessMode: return
        }
    }

    public func choose(_ field: TaskFormFieldID, _ option: String) {
        guard !busy else { return }
        errors[field] = nil
        switch field {
        case .mode: values.mode = BoardWrite.TaskMode(rawValue: option) ?? values.mode
        case .priority: values.priority = BoardView.Priority(rawValue: option) ?? values.priority
        case .qualityGate: values.qualityGate = option
        case .topics:
            if let at = values.topics.firstIndex(of: option) {
                values.topics.remove(at: at)
            } else {
                values.topics.append(option)
            }
        case .zone:
            let fromSpec = context.task.map { Self.reasonFromSpec($0, zone: values.zone, zones: context.zones) }
            values.zone = option
            if let declared = context.task?.zones.rows.first(where: { $0.id == option }) { values.accessMode = declared.mode }
            // The reason the form wrote from the spec follows the zone; one a person wrote stays.
            if let task = context.task, values.reason == fromSpec || values.reason.isEmpty {
                values.reason = Self.reasonFromSpec(task, zone: option, zones: context.zones)
            }
        case .accessMode: values.accessMode = BoardView.Mode(rawValue: option) ?? values.accessMode
        case .title, .goal, .nonGoals, .criteria, .zones, .reason, .alternative: return
        }
        onChange?()
    }

    public func setZone(_ zone: String, _ mode: BoardView.Mode?) {
        guard !busy else { return }
        errors[.zones] = nil
        values.zones[zone] = mode
    }

    public func use(_ field: TaskFormFieldID) {
        guard !busy, let draft else { return }
        errors[field] = nil
        switch field {
        case .goal: if let goal = draft.goal { values.goal = goal }
        case .nonGoals: if let nonGoals = draft.nonGoals { values.nonGoals = nonGoals }
        case .criteria: values.criteria = draft.acceptanceCriteria.joined(separator: "\n")
        case .zones: values.zones = draftZoneMap(draft)
        case .topics: values.topics = draft.topics
        case .priority: if let priority = draft.priority { values.priority = priority }
        case .qualityGate: if let gate = draft.qualityGate { values.qualityGate = gate }
        case .title, .mode, .zone, .accessMode, .reason, .alternative: return
        }
    }

    public func submit() {
        guard !busy, !closed else { return }
        errors = [:]
        notice = nil
        guard let write = write() else {
            onChange?()
            return
        }
        send(write)
    }

    public func extra() {
        guard !busy, !closed, case .scope(let board, let id) = kind, let title = context.task?.title, !title.isEmpty else { return }
        notice = nil
        send(ProposedWrite(board: board, task: .interview(task: id, request: String(title.prefix(2_000)))))
    }

    public func cancel() {
        guard !busy else { return }
        close(nil)
    }

    private func send(_ write: ProposedWrite) {
        busy = true
        let opened = propose(write) { [weak self] outcome in self?.ended(write, outcome) }
        if !opened {
            busy = false
            notice = TaskFormNotice(tone: .warning, text: "Another write is waiting in its sheet, so nothing was sent. Finish it first.")
        }
        onChange?()
    }

    /// How the write ended, as its sheet closed.
    private func ended(_ write: ProposedWrite, _ outcome: WriteOutcome?) {
        busy = false
        defer { onChange?() }
        guard let outcome else { return }
        let board = kind.board
        switch outcome {
        case .done(_, let made):
            if case .task(.interview) = write.kind {
                // The draft comes back to the form, as choices: nothing of it is applied.
                if let draft = made?.draft {
                    self.draft = draft
                    if let refusal = draft.refusal {
                        draftNotice = TaskFormNotice(tone: .warning, text: "\(board) would not draft it, in its words:", detail: [refusal])
                    } else {
                        let unknowns = draft.unknowns.isEmpty ? [] : ["It could not answer:"] + draft.unknowns
                        draftNotice = TaskFormNotice(
                            tone: .neutral,
                            text: draft.notice ?? "\(board) drafted answers for this spec. Nothing is applied until you choose it in the form.",
                            detail: unknowns)
                    }
                }
                return
            }
            close(outcome)
        case .refused(_, let message, let failures):
            // Each of the board's words under the field it is about; the whole of them over the
            // fields unless every one found its field, so that nothing is said twice.
            var placed = 0
            for failure in failures {
                guard let field = Self.field(of: failure.field, in: kind), Self.fields(of: kind).contains(field) else { continue }
                errors[field] = [errors[field], failure.message].compactMap { $0 }.joined(separator: " ")
                placed += 1
            }
            notice =
                placed > 0 && placed == failures.count
                ? TaskFormNotice(tone: .danger, text: "\(board) refused it. Its words are under the fields they are about.")
                : TaskFormNotice(tone: .danger, text: "\(board) refused it, in its words:", detail: [message])
        case .failed(let message, let sent):
            notice = TaskFormNotice(
                tone: sent ? .warning : .danger, text: sent ? "No answer came back that CC can read." : "Nothing was sent.",
                detail: [message])
        // CC-41: only a change of an owner's administration ends so, never a task's write; CC-62:
        // nor a move run as cycle.
        case .changed, .made, .ran:
            close(outcome)
        }
    }

    private func close(_ outcome: WriteOutcome?) {
        guard !closed else { return }
        closed = true
        onClose?(outcome)
    }

    /// The fields a form of `kind` shows.
    static func fields(of kind: TaskFormKind) -> Set<TaskFormFieldID> {
        switch kind {
        case .newTask, .fileTask: [.title]
        case .scope: [.goal, .nonGoals, .criteria, .zones, .mode, .topics, .priority, .qualityGate]
        case .askForAccess: [.zone, .accessMode, .reason, .alternative]
        }
    }

    /// The form's field a failure of the board's is about.
    static func field(of name: String, in kind: TaskFormKind) -> TaskFormFieldID? {
        switch (name, kind) {
        case ("title", _): .title
        case ("goal", _): .goal
        case ("non_goals", _): .nonGoals
        case ("acceptance_criteria", _): .criteria
        case ("affected_zones", _): .zones
        case ("quality_gate", _): .qualityGate
        case ("topics", _): .topics
        case ("priority", _): .priority
        case ("mode", .askForAccess): .accessMode
        case ("mode", _): .mode
        case ("zone_id", _): .zone
        case ("reason", _): .reason
        case ("alternative", _): .alternative
        default: nil
        }
    }

    // MARK: - The write

    /// The write the form holds, or nil, with why under the field, when it holds none to send.
    func write() -> ProposedWrite? {
        let board = kind.board
        switch kind {
        case .newTask:
            let title = values.title.trimmed
            guard !title.isEmpty else {
                errors[.title] = TaskFormText.needEmpty
                return nil
            }
            guard title.count <= 300 else {
                errors[.title] = "At most 300 characters: the board keeps no more of a title."
                return nil
            }
            return ProposedWrite(board: board, task: .create(title: title, requestedBy: context.pairer))
        case .fileTask(_, let plan, let item, let text, _):
            let title = values.title.trimmed
            guard title.count <= 300 else {
                errors[.title] = "At most 300 characters: the board keeps no more of a title."
                return nil
            }
            return ProposedWrite(board: board, task: .file(plan: plan, item: item, itemText: text, title: title.isEmpty ? nil : title))
        case .scope(_, let id):
            guard let fields = scopeChange(task: id) else { return nil }
            return ProposedWrite(board: board, task: .scope(title: context.task?.title ?? id, fields: fields))
        case .askForAccess(_, let id):
            guard let zone = values.zone else {
                errors[.zone] = "Choose the zone the work needs."
                return nil
            }
            let reason = values.reason.trimmed
            let alternative = values.alternative.trimmed
            if reason.isEmpty { errors[.reason] = "Say why the work needs it." }
            if alternative.isEmpty { errors[.alternative] = "Say what would happen if the answer were no." }
            for (field, text) in [(TaskFormFieldID.reason, reason), (.alternative, alternative)] where text.count > 500 {
                errors[field] = "At most 500 characters: the board's page shows no more."
            }
            guard errors.isEmpty else { return nil }
            let name = context.zones.first { $0.id == zone }?.name
            return ProposedWrite(
                board: board,
                task: .askForAccess(
                    task: id, title: context.task?.title ?? id, zone: zone, zoneName: name, mode: values.accessMode, reason: reason,
                    alternative: alternative))
        }
    }

    /// The fields a person changed, or nil, with why, when none changed or one cannot be sent.
    private func scopeChange(task id: String) -> BoardWrite.TaskScope? {
        let cut = Set(context.task?.scope?.cut ?? [])
        var change = BoardWrite.TaskScope(task: id)
        let goal = values.goal.trimmed
        if !cut.contains(.goal), goal != initial.goal.trimmed {
            if goal.isEmpty {
                errors[.goal] = "CC sends a goal only with words in it: write one, or leave it as it was."
            } else if goal.count > 3_000 {
                errors[.goal] = "At most 3,000 characters: the task's page shows no more."
            } else {
                change.goal = goal
            }
        }
        let nonGoals = values.nonGoals.trimmed
        if !cut.contains(.nonGoals), nonGoals != initial.nonGoals.trimmed {
            if nonGoals.count > 3_000 { errors[.nonGoals] = "At most 3,000 characters: the task's page shows no more." } else { change.nonGoals = nonGoals }
        }
        let criteria = Self.lines(values.criteria)
        if !cut.contains(.acceptanceCriteria), criteria != Self.lines(initial.criteria) {
            if criteria.count > 40 || criteria.contains(where: { $0.count > 500 }) {
                errors[.criteria] = "At most 40 criteria, each at most 500 characters: the task's page shows no more."
            } else {
                change.acceptanceCriteria = criteria
            }
        }
        if !cut.contains(.affectedZones), values.zones != initial.zones {
            // In the map's order, then the others by id: the order the form lists them.
            let order = zoneRows().map(\.id)
            change.affectedZones = order.compactMap { id in values.zones[id].map { BoardWrite.Zone(id: id, mode: $0) } }
            if (change.affectedZones?.count ?? 0) > 30 { errors[.zones] = "At most 30 zones: the task's page shows no more." }
        }
        if values.mode != initial.mode { change.mode = values.mode }
        if !cut.contains(.topics), values.topics != initial.topics {
            if values.topics.count > 12 { errors[.topics] = "At most 12: the task's page shows no more." } else { change.topics = values.topics }
        }
        if values.priority != initial.priority { change.priority = values.priority }
        if !cut.contains(.qualityGate), values.qualityGate != initial.qualityGate { change.qualityGate = values.qualityGate }
        guard errors.isEmpty else { return nil }
        guard change != BoardWrite.TaskScope(task: id) else {
            notice = TaskFormNotice(tone: .warning, text: "Nothing has changed, so there is nothing to send.")
            return nil
        }
        return change
    }
}

/// The Studio's one desk for the forms of CC-38: it holds at most one form at a time, and
/// hands each form's write to CC-29's desk. A form a person opens while another is up
/// brings that one forward instead.
@MainActor
public final class TaskFormDesk {
    public private(set) var current: TaskForm?
    /// Called with each form it opens, or the one already up: the app's, to show it.
    public var onOpen: (@MainActor (TaskForm) -> Void)?
    /// Called as each closes, once: the app's, to take it down.
    public var onClose: (@MainActor (TaskForm) -> Void)?

    private weak var studio: StudioModel?
    private let propose: TaskForm.Propose

    public init(studio: StudioModel?, propose: @escaping TaskForm.Propose) {
        self.studio = studio
        self.propose = propose
    }

    /// Opens a form of `kind`, with what the Studio's state holds; while one is up, shows it.
    @discardableResult
    public func open(_ kind: TaskFormKind) -> TaskForm {
        if let current {
            onOpen?(current)
            return current
        }
        let context = studio.map { TaskForm.Context(kind, state: $0.state) } ?? TaskForm.Context()
        let form = TaskForm(kind, context: context, propose: propose)
        form.onClose = { [weak self, weak form] outcome in
            guard let self, let form, self.current === form else { return }
            self.current = nil
            self.onClose?(form)
            // A task filed from here opens at its page.
            if case .done(_, let made)? = outcome, let task = made?.task {
                switch kind {
                case .newTask(let board), .fileTask(let board, _, _, _, _): self.studio?.open(.task(board, task))
                case .scope, .askForAccess: break
                }
            }
        }
        current = form
        onOpen?(form)
        return form
    }
}

extension String {
    /// The string without the spaces and line breaks around it.
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
