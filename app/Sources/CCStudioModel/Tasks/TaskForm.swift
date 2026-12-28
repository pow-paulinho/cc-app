import CCBoardView
import Foundation

// A form of CC-38 at work: what a person entered, what the board said, and the write it
// proposes. It sends nothing itself: its write goes to CC-29's desk, which shows the
// confirmation sheet, asks for Touch ID or the Mac's password, and sends it once. The form
// stays open under the sheet and learns how it ended as the sheet closes: done, it closes
// (or, for a draft, offers it); refused, it shows the board's words, under the fields they
// are about; cancelled, it is as it was.
//
// CC-74: the scope form and the amendment of a started task's ask read the task's spec whole
// (`task.spec`) before they show a field, so that each field is edited in full, never from what
// the task's page shows of it; the scope form sets the title and the files the task expects to
// touch too; and the amendment goes as the person signed in, which it says to do while nobody is.
//
// CC-85: the scope form says, as the person types, how near its task is to the gate: the count,
// Spec n/5, each answer it lacks and each zone that waits on its owner, in the gate's words, or
// that the gate would accept it now and the board decides. The core says it from its copy of the
// board's rules, and sends nothing to the board for it (GateReadinessPreview.swift); it changes
// nothing the form sends, and never keeps Save from sending.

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
    /// The form's second button: the board's draft, or, when the task's spec could not be read,
    /// reading it again (CC-74).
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
        /// CC-74: the task's spec whole, when the caller holds it already, as a catalog's or a
        /// test's form does. Without it, the scope form and the amendment read it as they open.
        public var spec: TaskSpecRead.Answer?
        /// CC-74: who an amendment of the ask goes as: the person signed in for the board, or
        /// nobody yet (the paired Mac, which cannot send it).
        public var person: ProposedWrite.Decider

        public init(
            task: PageView.TaskPage? = nil, zones: [BoardView.Zone] = [], zonesLeftOut: Int = 0, pairer: String? = nil,
            spec: TaskSpecRead.Answer? = nil, person: ProposedWrite.Decider = .pairedMac
        ) {
            self.task = task
            self.zones = zones
            self.zonesLeftOut = zonesLeftOut
            self.pairer = pairer
            self.spec = spec
            self.person = person
        }

        /// What the Studio's state holds for a form of `kind`.
        public init(_ kind: TaskFormKind, state: StudioState) {
            let board = kind.board
            var task: PageView.TaskPage?
            switch kind {
            case .scope(_, let id), .askForAccess(_, let id), .amend(_, let id): task = state.read(.task(board, id))?.task
            case .newTask, .fileTask: task = nil
            }
            let zones = state.views[board]?.view.zones
            self.init(
                task: task, zones: zones?.rows ?? [], zonesLeftOut: zones?.leftOut ?? 0, pairer: state.pairer(of: board),
                person: PagePresenter.decider(board, signedIn: state.signedIn))
        }
    }

    /// Where the scope form and the amendment are with the task's spec whole (CC-74).
    enum SpecStage: Equatable {
        /// Not a form of a task's spec.
        case none
        /// The core reads it: the form shows none of its fields until it came.
        case reading
        /// Read: the fields hold it whole, but those it could not answer whole, which they show.
        case read
        /// Not read, in the core's words: the form offers to read it again.
        case unreadable(String)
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
        /// CC-74: the files the task expects to touch, one a line.
        var expectedFiles = ""
        var zone: String?
        var accessMode: BoardView.Mode = .write
        var reason = ""
        var alternative = ""
    }

    private let context: Context
    private let propose: Propose
    /// What the form opened with, or, for a form of a task's spec, what the spec read whole holds
    /// (CC-74): a scope and an amendment send only what changed from it.
    private var initial: Values
    private var values: Values {
        didSet {
            guard values != oldValue else { return }
            askReadiness()
            onChange?()
        }
    }
    private var errors: [TaskFormFieldID: String] = [:]
    private var notice: TaskFormNotice?
    /// The draft the form offers: the board's auto-triage, then the interview's.
    private var draft: BoardWrite.Draft?
    private var draftNotice: TaskFormNotice?
    private var busy = false
    private var closed = false
    /// CC-74: the task's spec whole, once read, and where its read is.
    private var spec: TaskSpecRead.Answer?
    private var stage = SpecStage.none
    private let reader: (any TaskSpecReading)?
    /// CC-85: the scope form's preview of the gate, once the spec is read; nil for any other form.
    private let preview: GateReadinessPreview?

    /// A form of `kind`. `reader`: the core's read of a task's spec whole, which the scope form
    /// and the amendment make as they open unless `context` holds the spec (CC-74). `readiness`:
    /// the core's word on how near the task is to the gate, which the scope form asks as the
    /// person types (CC-85).
    public init(
        _ kind: TaskFormKind, context: Context, propose: @escaping Propose, reader: (any TaskSpecReading)? = nil,
        readiness: (any GateReadinessReading)? = nil
    ) {
        self.kind = kind
        self.context = context
        self.propose = propose
        self.reader = reader
        if case .scope(let board, let task) = kind {
            preview = GateReadinessPreview(board: board, task: task, reader: readiness)
        } else {
            preview = nil
        }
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
        // CC-74: the answers themselves come from the spec read whole; the board's auto-triage
        // draft rides on the task's page.
        if case .scope = kind, let task = context.task {
            draft = task.scope?.draft
            if draft != nil { draftNotice = TaskFormNotice(tone: .neutral, text: TaskFormText.autoTriage) }
        }
        self.values = values
        initial = values
        preview?.onChange = { [weak self] in self?.onChange?() }
        if kind.specTask != nil {
            if let spec = context.spec { take(spec) } else { readSpec() }
        }
    }

    // MARK: - The spec whole (CC-74)

    /// The form held as the core answered the read of its task's spec: for the catalog and the tests.
    public func hold(_ answer: TaskSpecRead.Answer) {
        take(answer)
    }

    /// Reads the task's spec whole: while the core reads it, the form shows none of its fields.
    private func readSpec() {
        guard let task = kind.specTask else { return }
        let board = kind.board
        guard let reader else {
            take(TaskSpecRead.Answer(board: board.description, task: task, status: .unreachable, message: "CC's core is not running, so nothing was read."))
            return
        }
        stage = .reading
        notice = nil
        onChange?()
        Task { [weak self] in
            let answer = await reader.spec(board: board, task: task)
            self?.take(answer)
        }
    }

    /// The spec as the core answered it: the fields hold it whole, and send only what changes
    /// from it; or why it could not be read.
    private func take(_ answer: TaskSpecRead.Answer) {
        guard !closed, answer.task == kind.specTask else { return }
        guard answer.status == .content, answer.state != nil else {
            stage = .unreadable(answer.message ?? "\(kind.board) answered nothing CC can read.")
            onChange?()
            return
        }
        spec = answer
        var read = values
        read.title = answer.title ?? ""
        read.goal = answer.goal ?? ""
        read.nonGoals = answer.nonGoals ?? ""
        read.criteria = (answer.acceptanceCriteria ?? []).joined(separator: "\n")
        read.zones = Dictionary((answer.affectedZones ?? []).map { ($0.id, $0.mode) }, uniquingKeysWith: { first, _ in first })
        read.mode = answer.mode ?? .standard
        read.topics = answer.topics ?? []
        read.priority = answer.priority ?? .noPriority
        let gate = answer.qualityGate ?? ""
        read.qualityGate = gate.isEmpty ? "none" : gate
        read.expectedFiles = (answer.expectedFiles ?? []).joined(separator: "\n")
        initial = read
        errors = [:]
        stage = .read
        values = read
        // CC-85: the preview of the gate, with the spec as read, however few answers changed.
        askReadiness()
        onChange?()
    }

    /// What a form of a task's spec says over its fields while the spec is not read, and an
    /// amendment while nobody who can send it is signed in, or once its task left review.
    private var specNotice: TaskFormNotice? {
        guard let id = kind.specTask else { return nil }
        let board = kind.board
        switch stage {
        case .none: return nil
        case .reading: return TaskFormNotice(tone: .neutral, text: "Reading the spec of \(id) from \(board)…")
        case .unreadable(let message):
            return TaskFormNotice(tone: .warning, text: "CC could not read the spec of \(id), so there is nothing to change yet.", detail: [message])
        case .read:
            guard case .amend = kind else { return nil }
            if context.person == .pairedMac {
                return TaskFormNotice(
                    tone: .warning, text: "Sign in to amend the ask of \(id). Nothing is sent from this form until then.",
                    detail: [
                        "\(board) takes a change to what a started task was started to do only from a person, through their own session, never from this Mac's key. To sign in: \(AccountPresenter.menuSignIn) in CC's menu."
                    ])
            }
            if let state = spec?.state, !TaskFormText.amendStates.contains(state) {
                return TaskFormNotice(
                    tone: .warning, text: "\(id) is \(state) now: the ask of a task is amended only In Progress or In Review.")
            }
            return nil
        }
    }

    /// Whether the form can propose its write: a form of a task's spec once the spec is read,
    /// and an amendment as the person signed in, of a task In Progress or In Review.
    private var canSubmit: Bool {
        guard kind.specTask != nil else { return true }
        guard stage == .read else { return false }
        guard case .amend = kind else { return true }
        return context.person != .pairedMac && spec?.state.map(TaskFormText.amendStates.contains) == true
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
            title = (spec?.state ?? context.task?.state) == "Todo" ? "Edit the spec of \(id)" : "Scope \(id)"
            eyebrow = "\(board) · \(id)"
            lede =
                "The four answers before the gate, the title and the files it expects to touch. Only what you change is sent, and \(board) says whether the gate takes it."
            fields = stage == .read ? Self.scopeFields.compactMap(specField) : []
            submit = "Save"
            if stage == .read {
                extra = TaskFormButton(
                    text: "Draft from the title…", voiceOver: "Ask \(board) to draft the four answers from the title",
                    isEnabled: !busy && !draftTitle.isEmpty)
            }
        case .amend(_, let id):
            title = "Amend the ask of \(id)"
            eyebrow = "\(board) · \(id)"
            lede = TaskFormText.amendLede(id)
            fields = stage == .read ? Self.amendFields.compactMap(specField) : []
            if stage == .read, let email = context.person.email {
                footer = "Sent as \(email), with your own session: \(board) records the change on \(id) in your name, with the text it replaces."
            }
            submit = "Save"
        case .askForAccess(_, let id):
            title = "Ask for access"
            eyebrow = "\(board) · \(id)"
            lede = "The zone's owner decides it on \(board). CC asks; it does not decide."
            fields = accessFields()
            footer = "The board records whoever paired this Mac as asking" + (context.pairer.map { ": \($0)." } ?? ".")
            submit = "Ask"
        }
        // CC-74: the spec could not be read: the form offers to read it again.
        if case .unreadable = stage, let id = kind.specTask {
            extra = TaskFormButton(text: "Read again", voiceOver: "Read the spec of \(id) from \(board) again", isEnabled: !busy)
        }
        let shown = notice ?? specNotice ?? draftNotice
        return TaskFormScreen(
            title: title, eyebrow: eyebrow, lede: lede, notice: shown, fields: fields, readiness: readiness, footer: footer,
            submit: TaskFormButton(text: submit, isEnabled: !busy && canSubmit), extra: extra, cancel: "Cancel", isBusy: busy,
            voiceOver: shown.map { ([$0.text] + $0.detail).joined(separator: " ") } ?? "")
    }

    /// The title the board's draft is asked from: the task's, as the board holds it.
    private var draftTitle: String {
        spec?.title ?? context.task?.title ?? ""
    }

    private func field(
        _ id: TaskFormFieldID, label: String, hint: String? = nil, input: TaskFormField.Input, suggestion: TaskFormSuggestion? = nil
    ) -> TaskFormField {
        TaskFormField(id: id, label: label, hint: hint, error: errors[id], gate: gateWords(id), input: input, suggestion: suggestion)
    }

    /// The scope form's fields, in the order it shows them: the one place they are listed
    /// (CC-74), so that a field added later goes here, and nowhere else.
    static let scopeFields: [TaskFormFieldID] = [
        .title, .goal, .nonGoals, .criteria, .zones, .expectedFiles, .mode, .topics, .priority, .qualityGate,
    ]
    /// The amendment's (CC-74): the ask, as the console's Amend the ask walks it.
    static let amendFields: [TaskFormFieldID] = [.goal, .nonGoals, .criteria]

    /// One field of a form of a task's spec, from the spec read whole: a field the core could not
    /// answer whole is shown and not offered to change (CC-74); the scope form offers the board's
    /// draft beside the fields it answers, the amendment none.
    private func specField(_ id: TaskFormFieldID) -> TaskFormField? {
        let cut = Set(spec?.cut ?? [])
        let draft = kind.isScope ? self.draft : nil
        func whole(_ part: TaskSpecRead.Field, _ input: TaskFormField.Input) -> TaskFormField.Input {
            cut.contains(part) ? .readOnly(Self.readOnly(part, task: context.task)) : input
        }
        func suggest(_ part: TaskSpecRead.Field?, _ text: String?, _ differs: Bool) -> TaskFormSuggestion? {
            guard let text, !text.isEmpty, differs, part.map({ !cut.contains($0) }) ?? true else { return nil }
            return TaskFormSuggestion(text: "Suggested: \(text)", use: "Use", voiceOver: "Suggested: \(text). Use it")
        }
        switch id {
        case .title:
            return field(
                .title, label: TaskFormText.taskTitle, hint: TaskFormText.taskTitleHint,
                input: whole(.title, .text(values.title, placeholder: TaskFormText.needPlaceholder)))
        case .goal:
            return field(
                .goal, label: TaskFormText.goal, input: whole(.goal, .paragraph(values.goal, placeholder: TaskFormText.goalPlaceholder)),
                suggestion: suggest(.goal, draft?.goal, draft?.goal != values.goal.trimmed))
        case .nonGoals:
            return field(
                .nonGoals, label: TaskFormText.nonGoals, hint: TaskFormText.nonGoalsHint,
                input: whole(.nonGoals, .paragraph(values.nonGoals, placeholder: TaskFormText.nonGoalsPlaceholder)),
                suggestion: suggest(.nonGoals, draft?.nonGoals, draft?.nonGoals != values.nonGoals.trimmed))
        case .criteria:
            let draftCriteria = draft?.acceptanceCriteria ?? []
            return field(
                .criteria, label: TaskFormText.criteria, hint: "One a line: Option-Return starts the next.",
                input: whole(.acceptanceCriteria, .lines(values.criteria, placeholder: TaskFormText.criteriaPlaceholder)),
                suggestion: suggest(.acceptanceCriteria, draftCriteria.joined(separator: "; "), draftCriteria != Self.lines(values.criteria)))
        case .zones:
            let zoneHint = context.zones.isEmpty && values.zones.isEmpty ? TaskFormText.noZoneMap : TaskFormText.zonesHint
            let more = context.zonesLeftOut > 0 ? " \(context.zonesLeftOut) more zones of the map are not listed here." : ""
            let draftZones = draft.map { $0.affectedZones.map { "\($0.id) (\($0.mode.rawValue))\($0.why.map { ": \($0)" } ?? "")" } }
            return field(
                .zones, label: TaskFormText.zones, hint: zoneHint + more, input: whole(.affectedZones, .zones(zoneRows())),
                suggestion: suggest(
                    .affectedZones, draftZones.map { $0.isEmpty ? "None" : $0.joined(separator: "; ") },
                    draft.map { draftZoneMap($0) != values.zones } ?? false))
        case .expectedFiles:
            return field(
                .expectedFiles, label: TaskFormText.expectedFiles, hint: TaskFormText.expectedFilesHint,
                input: whole(.expectedFiles, .lines(values.expectedFiles, placeholder: TaskFormText.expectedFilesPlaceholder)))
        case .mode:
            return field(
                .mode, label: TaskFormText.mode, hint: values.mode == .spike ? TaskFormText.spikeHint : TaskFormText.ordinaryHint,
                input: .choice([
                    TaskFormOption(id: BoardWrite.TaskMode.standard.rawValue, text: TaskFormText.ordinary, isChosen: values.mode == .standard),
                    TaskFormOption(id: BoardWrite.TaskMode.spike.rawValue, text: TaskFormText.spike, isChosen: values.mode == .spike),
                ]))
        case .topics:
            return field(
                .topics, label: TaskFormText.topics, hint: TaskFormText.topicsHint, input: whole(.topics, .several(topicOptions())),
                suggestion: suggest(
                    .topics, draft.map { $0.topics.joined(separator: ", ") }, draft.map { !$0.topics.isEmpty && $0.topics != values.topics } ?? false))
        case .priority:
            return field(
                .priority, label: TaskFormText.priority,
                input: .choice(
                    BoardView.Priority.allCases.map {
                        TaskFormOption(id: $0.rawValue, text: TaskFormText.label($0), isChosen: values.priority == $0)
                    }),
                suggestion: suggest(nil, draft?.priority.map(TaskFormText.label), draft?.priority.map { $0 != values.priority } ?? false))
        case .qualityGate:
            return field(
                .qualityGate, label: TaskFormText.qualityGate, hint: TaskFormText.qualityGateHint,
                input: whole(
                    .qualityGate,
                    .choice(
                        Self.withCurrent(TaskFormText.gateChoices, values.qualityGate).map {
                            TaskFormOption(id: $0, text: $0, isChosen: values.qualityGate == $0)
                        })),
                suggestion: suggest(.qualityGate, draft?.qualityGate, draft?.qualityGate != values.qualityGate))
        case .zone, .accessMode, .reason, .alternative:
            return nil
        }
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

    /// What a field the core could not answer whole says in its place (CC-74): what the task's
    /// page shows of it, and why the form leaves it as the board holds it.
    static func readOnly(_ part: TaskSpecRead.Field, task: PageView.TaskPage?) -> String {
        let shown: String? =
            switch part {
            case .title: task?.title
            case .goal: task?.goal
            case .nonGoals: task?.nonGoals
            case .acceptanceCriteria: task.map { $0.criteria.rows.map(\.text).joined(separator: "\n") }
            case .affectedZones: task.map { $0.zones.rows.map { "\($0.id) (\($0.mode.rawValue))" }.joined(separator: ", ") }
            case .topics: task.map { $0.topics.rows.joined(separator: ", ") }
            case .qualityGate: task?.qualityGate
            case .expectedFiles: task.map { $0.expectedFiles.rows.joined(separator: "\n") }
            }
        let why = TaskFormText.leftAsItIs(part)
        guard let shown, !shown.isEmpty else { return why }
        return "\(shown)\n\(why)"
    }

    // MARK: - How near the task is to the gate (CC-85)

    /// The preview as the core answered it: for the catalog and the tests.
    public func hold(_ state: GateReadinessPreview.State) {
        preview?.hold(state)
        onChange?()
    }

    /// The answers as they stand, to the preview of the gate, once the spec is read.
    private func askReadiness() {
        guard stage == .read, let preview else { return }
        preview.update(readinessAnswers())
    }

    /// The spec as the task would stand with the form sent, as the preview of the gate asks with
    /// it: the goal, the non-goals and the criteria as the form holds them, blank or not, so that
    /// the preview says what the gate would say of what is typed; and the zones whenever the form
    /// would send them: once changed, or whatever they are when the task declares none at all
    /// (CC-87). Left out, and so as the board holds it: the zones of a task that declares them,
    /// while they are as read; the quality gate while it is as read, as the form sends it only
    /// once changed, and its read cannot tell the board's empty quality gate from the answer it
    /// shows for it; a field the core could not read whole, which the form leaves as it is; and
    /// one past what the form sends, which it does not.
    func readinessAnswers() -> GateReadiness.Answers {
        let cut = Set(spec?.cut ?? [])
        var answers = GateReadiness.Answers()
        let long = BoardWrite.specTextLength
        let goal = values.goal.trimmed
        if !cut.contains(.goal), goal.utf16.count <= long { answers.goal = goal }
        let nonGoals = values.nonGoals.trimmed
        if !cut.contains(.nonGoals), nonGoals.utf16.count <= long { answers.nonGoals = nonGoals }
        let criteria = Self.lines(values.criteria)
        if !cut.contains(.acceptanceCriteria), criteria.count <= BoardWrite.specCriteriaCount,
            criteria.allSatisfy({ $0.utf16.count <= BoardWrite.specCriterionLength })
        {
            answers.acceptanceCriteria = criteria
        }
        if !cut.contains(.affectedZones), values.zones != initial.zones || declaresZones {
            let zones = zoneRows().compactMap { row in values.zones[row.id].map { GateReadiness.Answers.Zone(id: row.id, mode: $0) } }
            if zones.count <= Self.zonesMost { answers.affectedZones = zones }
        }
        if !cut.contains(.qualityGate), values.qualityGate != initial.qualityGate, values.qualityGate.utf16.count <= Self.gateLength {
            answers.qualityGate = values.qualityGate
        }
        return answers
    }

    /// The most zones a task declares: what its page shows, and what the core takes.
    static let zonesMost = 30

    /// Whether the form sends the zones whatever they are (CC-87): the task holds no list of
    /// zones at all, which the gate refuses until it declares one, even an empty one ("Declare
    /// which risky areas this touches, or declare none."). The form then sends the zones the
    /// person chose, or none, as the console's scope form does, and its confirmation says which.
    /// Not when the core could not read the zones whole, which the form leaves as the board holds
    /// them, nor when the answer does not say.
    private var declaresZones: Bool {
        spec?.zonesDeclared == false && !(spec?.cut ?? []).contains(.affectedZones)
    }
    /// The most UTF-16 code units of a quality gate the core takes, as the board's task holds one.
    static let gateLength = 100

    /// The gate's words about the answer a field of the scope form gives, as the preview last
    /// said them; nil for a field the gate says nothing of.
    private func gateWords(_ id: TaskFormFieldID) -> String? {
        guard case .said(let summary)? = readiness else { return nil }
        let answer: GateReadiness.Gap.Field
        switch id {
        case .goal: answer = .goal
        case .nonGoals: answer = .nonGoals
        case .criteria: answer = .acceptanceCriteria
        case .zones: answer = .affectedZones
        default: return nil
        }
        let words = summary.words(answer)
        return words.isEmpty ? nil : words.joined(separator: "\n")
    }

    /// What the scope form shows of how near its task is to the gate: nothing until the spec is
    /// read and the core has answered once.
    private var readiness: TaskFormReadiness? {
        guard stage == .read, case .scope(let board, let id) = kind, let preview else { return nil }
        switch preview.state {
        case .none: return nil
        case .said(let readiness): return .said(GateReadinessSummary(readiness))
        case .unsaid:
            return .unsaid("CC's core did not say how near \(id) is to the gate. \(board) decides, when the task is moved to In Progress.")
        }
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
        case .expectedFiles: values.expectedFiles = text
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
        case .title, .goal, .nonGoals, .criteria, .zones, .reason, .alternative, .expectedFiles: return
        }
        onChange?()
    }

    public func setZone(_ zone: String, _ mode: BoardView.Mode?) {
        guard !busy else { return }
        errors[.zones] = nil
        values.zones[zone] = mode
    }

    public func use(_ field: TaskFormFieldID) {
        guard !busy, kind.isScope, let draft else { return }
        errors[field] = nil
        switch field {
        case .goal: if let goal = draft.goal { values.goal = goal }
        case .nonGoals: if let nonGoals = draft.nonGoals { values.nonGoals = nonGoals }
        case .criteria: values.criteria = draft.acceptanceCriteria.joined(separator: "\n")
        case .zones: values.zones = draftZoneMap(draft)
        case .topics: values.topics = draft.topics
        case .priority: if let priority = draft.priority { values.priority = priority }
        case .qualityGate: if let gate = draft.qualityGate { values.qualityGate = gate }
        case .title, .mode, .zone, .accessMode, .reason, .alternative, .expectedFiles: return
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
        guard !busy, !closed else { return }
        // CC-74: the spec could not be read: read it again.
        if case .unreadable = stage {
            readSpec()
            return
        }
        let title = draftTitle
        guard case .scope(let board, let id) = kind, stage == .read, !title.isEmpty else { return }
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
        preview?.close()
        onClose?(outcome)
    }

    /// The fields a form of `kind` shows.
    static func fields(of kind: TaskFormKind) -> Set<TaskFormFieldID> {
        switch kind {
        case .newTask, .fileTask: [.title]
        case .scope: Set(scopeFields)
        case .askForAccess: [.zone, .accessMode, .reason, .alternative]
        case .amend: Set(amendFields)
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
        case ("expected_files", _): .expectedFiles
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
            // Counted in UTF-16 code units, as the core and the board count them (CC-87).
            guard title.utf16.count <= 300 else {
                errors[.title] = "At most 300 characters: the board keeps no more of a title."
                return nil
            }
            return ProposedWrite(board: board, task: .create(title: title, requestedBy: context.pairer))
        case .fileTask(_, let plan, let item, let text, _):
            let title = values.title.trimmed
            guard title.utf16.count <= 300 else {
                errors[.title] = "At most 300 characters: the board keeps no more of a title."
                return nil
            }
            return ProposedWrite(board: board, task: .file(plan: plan, item: item, itemText: text, title: title.isEmpty ? nil : title))
        case .scope(_, let id):
            guard stage == .read, let fields = scopeChange(task: id) else { return nil }
            return ProposedWrite(board: board, task: .scope(title: spec?.title ?? context.task?.title ?? id, fields: fields))
        case .amend(_, let id):
            // CC-74: as the person signed in, once the spec is read; the board says the rest.
            guard canSubmit, let fields = amendChange(task: id) else { return nil }
            return ProposedWrite(board: board, task: .amend(title: spec?.title ?? context.task?.title ?? id, fields: fields))
        case .askForAccess(_, let id):
            guard let zone = values.zone else {
                errors[.zone] = "Choose the zone the work needs."
                return nil
            }
            let reason = values.reason.trimmed
            let alternative = values.alternative.trimmed
            if reason.isEmpty { errors[.reason] = "Say why the work needs it." }
            if alternative.isEmpty { errors[.alternative] = "Say what would happen if the answer were no." }
            for (field, text) in [(TaskFormFieldID.reason, reason), (.alternative, alternative)] where text.utf16.count > 500 {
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
        let cut = Set(spec?.cut ?? [])
        var change = BoardWrite.TaskScope(task: id)
        // CC-74: the title, one line, as the board keeps it. Each length here is counted as the core
        // and the board count it, in UTF-16 code units, as a move's note is (CC-83).
        let title = values.title.trimmed
        if !cut.contains(.title), title != initial.title.trimmed {
            if title.isEmpty {
                errors[.title] = "A task has a title: write one, or leave it as it was."
            } else if title.utf16.count > BoardWrite.specTitleLength {
                errors[.title] = "At most \(BoardWrite.specTitleLength) characters: the board keeps no more of a title."
            } else if title.unicodeScalars.contains(where: { CharacterSet.newlines.contains($0) || CharacterSet.controlCharacters.contains($0) }) {
                errors[.title] = "One line: a title holds no line break."
            } else {
                change.title = title
            }
        }
        let ask = askChange(cut: cut)
        change.goal = ask.goal
        change.nonGoals = ask.nonGoals
        change.acceptanceCriteria = ask.acceptanceCriteria
        if !cut.contains(.affectedZones), values.zones != initial.zones || declaresZones {
            // In the map's order, then the others by id: the order the form lists them.
            let order = zoneRows().map(\.id)
            change.affectedZones = order.compactMap { id in values.zones[id].map { BoardWrite.Zone(id: id, mode: $0) } }
            if (change.affectedZones?.count ?? 0) > 30 { errors[.zones] = "At most 30 zones: the task's page shows no more." }
        }
        // CC-74: the files it expects to touch, as the board keeps them.
        if !cut.contains(.expectedFiles), let files = expectedFiles(), files != Self.keptFiles(initial.expectedFiles) {
            change.expectedFiles = files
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

    /// The ask a person changed (CC-74): an amendment's fields, or nil, with why, when none
    /// changed or one cannot be sent.
    private func amendChange(task id: String) -> BoardWrite.TaskAmend? {
        let ask = askChange(cut: Set(spec?.cut ?? []))
        guard errors.isEmpty else { return nil }
        let change = BoardWrite.TaskAmend(task: id, goal: ask.goal, nonGoals: ask.nonGoals, acceptanceCriteria: ask.acceptanceCriteria)
        guard !change.isEmpty else {
            notice = TaskFormNotice(tone: .warning, text: "Nothing has changed, so there is nothing to send.")
            return nil
        }
        return change
    }

    /// The goal, the non-goals and the criteria, each only when a person changed it and the
    /// core sends it whole: the scope form's and the amendment's alike. What cannot be sent says
    /// why under its field.
    private func askChange(cut: Set<TaskSpecRead.Field>) -> BoardWrite.TaskAmend {
        var ask = BoardWrite.TaskAmend(task: "")
        let long = BoardWrite.specTextLength
        let goal = values.goal.trimmed
        if !cut.contains(.goal), goal != initial.goal.trimmed {
            if goal.isEmpty {
                errors[.goal] = "CC sends a goal only with words in it: write one, or leave it as it was."
            } else if goal.utf16.count > long {
                errors[.goal] = "At most 20,000 characters: the most CC sends of a goal."
            } else {
                ask.goal = goal
            }
        }
        let nonGoals = values.nonGoals.trimmed
        if !cut.contains(.nonGoals), nonGoals != initial.nonGoals.trimmed {
            if nonGoals.utf16.count > long {
                errors[.nonGoals] = "At most 20,000 characters: the most CC sends of the non-goals."
            } else {
                ask.nonGoals = nonGoals
            }
        }
        let criteria = Self.lines(values.criteria)
        if !cut.contains(.acceptanceCriteria), criteria != Self.lines(initial.criteria) {
            if criteria.count > BoardWrite.specCriteriaCount || criteria.contains(where: { $0.utf16.count > BoardWrite.specCriterionLength }) {
                errors[.criteria] = "At most 100 criteria, each at most 2,000 characters: the most CC sends."
            } else {
                ask.acceptanceCriteria = criteria
            }
        }
        return ask
    }

    /// The files the person typed, as the board keeps them, each once (CC-74); nil, with why under
    /// the field, when one is not a path the board keeps.
    private func expectedFiles() -> [String]? {
        var files: [String] = []
        for line in values.expectedFiles.split(separator: "\n", omittingEmptySubsequences: true).map(String.init) {
            guard let path = BoardWrite.keptExpectedFile(line) else { continue }
            guard BoardWrite.isExpectedFile(path) else {
                let shown = line.trimmed.prefix(60)
                errors[.expectedFiles] =
                    path.hasPrefix("..")
                    ? "\"\(shown)\" leads out of the repository: each path is from its root."
                    : path.utf16.count > BoardWrite.expectedFileLength
                        ? "At most \(BoardWrite.expectedFileLength) characters a path: \"\(shown)…\" is longer."
                        : "\"\(shown)\" is not a path the board keeps: one a line, from the repository's root, with no space at either end."
                return nil
            }
            if !files.contains(path) { files.append(path) }
        }
        guard files.count <= BoardWrite.expectedFilesCount else {
            errors[.expectedFiles] = "At most \(BoardWrite.expectedFilesCount) files: the board keeps no more."
            return nil
        }
        return files
    }

    /// The files of the spec read whole, one a line, as a list: what the board keeps already.
    static func keptFiles(_ text: String) -> [String] {
        var files: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if let path = BoardWrite.keptExpectedFile(String(line)), !files.contains(path) { files.append(path) }
        }
        return files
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
    /// CC-74: the core's read of a task's spec whole, for the scope form and the amendment.
    private let reader: (any TaskSpecReading)?
    /// CC-85: the core's word on how near a task is to the gate, for the scope form.
    private let readiness: (any GateReadinessReading)?

    public init(
        studio: StudioModel?, propose: @escaping TaskForm.Propose, reader: (any TaskSpecReading)? = nil,
        readiness: (any GateReadinessReading)? = nil
    ) {
        self.studio = studio
        self.propose = propose
        self.reader = reader
        self.readiness = readiness
    }

    /// Opens a form of `kind`, with what the Studio's state holds; while one is up, shows it.
    @discardableResult
    public func open(_ kind: TaskFormKind) -> TaskForm {
        if let current {
            onOpen?(current)
            return current
        }
        let context = studio.map { TaskForm.Context(kind, state: $0.state) } ?? TaskForm.Context()
        let form = TaskForm(kind, context: context, propose: propose, reader: reader, readiness: readiness)
        form.onClose = { [weak self, weak form] outcome in
            guard let self, let form, self.current === form else { return }
            self.current = nil
            self.onClose?(form)
            // A task filed from here opens at its page.
            if case .done(_, let made)? = outcome, let task = made?.task {
                switch kind {
                case .newTask(let board), .fileTask(let board, _, _, _, _): self.studio?.open(.task(board, task))
                case .scope, .askForAccess, .amend: break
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
