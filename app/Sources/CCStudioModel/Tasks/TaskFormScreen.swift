import CCBoardView
import Foundation

// The forms of CC-38: a new task, a task filed on a plan's item, the scoping form with the
// four answers, and asking for access. Each is a ``TaskFormScreen`` the view lays out and
// decides nothing of; each sends what it holds through CC-29's confirmation sheet. The
// questions and their hints are the console's words (pow/commitcycle
// apps/dashboard/src/components/IntakeDialog.vue, ScopeForm.vue, task/TaskZoneApproval.vue).

/// Which form, and of what.
public enum TaskFormKind: Hashable, Sendable {
    /// A new task on a board.
    case newTask(BoardName)
    /// A task filed on an active plan's item: `stale`, the item's work is bound to an earlier
    /// text, and the task files the difference.
    case fileTask(BoardName, plan: String, item: String, text: String, stale: Bool)
    /// The four answers and their properties of a task in Triage or Todo.
    case scope(BoardName, task: String)
    /// An access request for a task in Todo or In Progress.
    case askForAccess(BoardName, task: String)
    /// CC-74: the ask of a task In Progress or In Review, its goal, non-goals and criteria,
    /// amended as the person signed in.
    case amend(BoardName, task: String)

    public var board: BoardName {
        switch self {
        case .newTask(let board), .fileTask(let board, _, _, _, _), .scope(let board, _), .askForAccess(let board, _), .amend(let board, _): board
        }
    }

    /// The task whose spec the form changes, which it reads whole before it shows a field: the
    /// scope form's and the amendment's (CC-74). Nil for any other form.
    public var specTask: String? {
        switch self {
        case .scope(_, let task), .amend(_, let task): task
        case .newTask, .fileTask, .askForAccess: nil
        }
    }

    /// Whether it is the scope form, which offers the board's draft.
    var isScope: Bool {
        if case .scope = self { return true }
        return false
    }
}

/// A form at one moment.
public struct TaskFormScreen: Equatable, Sendable {
    /// 'New task', 'Scope CC-3', 'Ask for access'.
    public let title: String
    /// What the form is of: 'pow/cc-app', 'pow/cc-app · CC-3'.
    public let eyebrow: String
    /// What the form does, in a line or two.
    public let lede: String?
    /// The board's words after a refusal, a draft's notice, or why nothing was sent.
    public let notice: TaskFormNotice?
    public let fields: [TaskFormField]
    /// CC-85: the scope form's: how near the task is to the gate with the answers as they stand,
    /// by the board's rules, live as the person types. It keeps nothing from being sent.
    public let readiness: TaskFormReadiness?
    /// Under the fields: who the board records as asking.
    public let footer: String?
    /// The button that opens the confirmation sheet.
    public let submit: TaskFormButton
    /// A second button: the board's draft of the four answers, a write the form can propose;
    /// or, when the task's spec could not be read, Read again (CC-74).
    public let extra: TaskFormButton?
    /// Cancel, or Escape: the form closes and nothing is sent.
    public let cancel: String
    /// A confirmation sheet of this form's is up: the form waits for it.
    public let isBusy: Bool
    /// What VoiceOver says as the form changes: the notice, when there is one.
    public let voiceOver: String
}

/// A line over a form's fields.
public struct TaskFormNotice: Equatable, Sendable {
    public let tone: WriteSheetStatus.Tone
    public let text: String
    /// The board's own words, whole, each a paragraph under the line.
    public let detail: [String]

    public init(tone: WriteSheetStatus.Tone, text: String, detail: [String] = []) {
        self.tone = tone
        self.text = text
        self.detail = detail
    }
}

/// A button of a form.
public struct TaskFormButton: Equatable, Sendable {
    public let text: String
    public let voiceOver: String
    public let isEnabled: Bool

    public init(text: String, voiceOver: String? = nil, isEnabled: Bool = true) {
        self.text = text
        self.voiceOver = voiceOver ?? text
        self.isEnabled = isEnabled
    }
}

/// A field of a form, by what it holds.
public enum TaskFormFieldID: String, Sendable, Hashable, CaseIterable {
    case title, goal, nonGoals, criteria, zones, mode, topics, priority, qualityGate
    case zone, accessMode, reason, alternative
    // CC-74
    case expectedFiles
}

/// One question of a form, with what it holds now.
public struct TaskFormField: Equatable, Sendable, Identifiable {
    /// What a person enters.
    public enum Input: Equatable, Sendable {
        /// One line.
        case text(String, placeholder: String)
        /// Several lines.
        case paragraph(String, placeholder: String)
        /// One entry a line: the criteria.
        case lines(String, placeholder: String)
        /// One of the options.
        case choice([TaskFormOption])
        /// Any of the options, each on or off.
        case several([TaskFormOption])
        /// Each zone not touched, read or written.
        case zones([TaskFormZone])
        /// Shown, and not offered to change: the core could not answer it whole, so the form
        /// leaves it as the board has it (CC-74).
        case readOnly(String)
    }

    public let id: TaskFormFieldID
    /// The question.
    public let label: String
    public let hint: String?
    /// The board's words about this field after a refusal, or the form's own.
    public let error: String?
    /// CC-85: in the scope form, the gate's own words about this answer as it stands, by the
    /// board's rules: what it lacks, and for the zones each zone that waits on its owner. Under
    /// the hint, until the board's own words after a refusal take their place.
    public let gate: String?
    public let input: Input
    /// The draft's answer, when it differs: 'Suggested: …', and Use.
    public let suggestion: TaskFormSuggestion?
    /// The question, then the error, or the hint and the gate's words: what VoiceOver reads for
    /// the field.
    public let voiceOver: String

    public init(
        id: TaskFormFieldID, label: String, hint: String? = nil, error: String? = nil, gate: String? = nil, input: Input,
        suggestion: TaskFormSuggestion? = nil
    ) {
        self.id = id
        self.label = label
        self.hint = hint
        self.error = error
        self.gate = gate
        self.input = input
        self.suggestion = suggestion
        self.voiceOver = ([label] + (error.map { [$0] } ?? [hint, gate].compactMap { $0 })).joined(separator: ". ")
    }

    /// What VoiceOver says under the question: the error, or the hint and the gate's words.
    public var spokenHint: String {
        error ?? [hint, gate].compactMap { $0 }.joined(separator: " ")
    }
}

/// An option of a choice.
public struct TaskFormOption: Equatable, Sendable, Identifiable {
    public let id: String
    public let text: String
    /// What choosing it means, under the choices while it is chosen.
    public let hint: String?
    public let isChosen: Bool

    public init(id: String, text: String, hint: String? = nil, isChosen: Bool) {
        self.id = id
        self.text = text
        self.hint = hint
        self.isChosen = isChosen
    }
}

/// A zone of the board's map, and how the task touches it.
public struct TaskFormZone: Equatable, Sendable, Identifiable {
    public let id: String
    /// 'The core (core)'.
    public let name: String
    /// 'High risk', or that the board's map does not hold it.
    public let detail: String?
    /// Nil: not touched.
    public let mode: BoardView.Mode?
    public let voiceOver: String

    public init(id: String, name: String, detail: String?, mode: BoardView.Mode?) {
        self.id = id
        self.name = name
        self.detail = detail
        self.mode = mode
        let how =
            switch mode {
            case nil: "not touched"
            case .read: "read"
            case .write: "written"
            }
        self.voiceOver = [name, detail, how].compactMap { $0 }.joined(separator: ", ")
    }
}

/// What a draft answers for a field: offered as a choice, never applied by itself.
public struct TaskFormSuggestion: Equatable, Sendable {
    /// 'Suggested: …'.
    public let text: String
    /// 'Use'.
    public let use: String
    public let voiceOver: String
}

/// The console's words for the forms, and the facts a scope's sheet shows.
public enum TaskFormText {
    // A new task: IntakeDialog.vue.
    public static let newTitle = "New task"
    public static let need = "What do you need?"
    public static let needPlaceholder = "Add a dismissable discount banner to the pricing page"
    public static let needHint =
        "One line is enough. It lands in Triage unscoped — the four questions come later, at the gate, and they take about three minutes."
    public static let needEmpty = "Say what you need in one line. Anything is better than nothing."
    public static let addToTriage = "Add to Triage"

    // The scoping form: ScopeForm.vue.
    public static let goal = "What should it do?"
    public static let goalPlaceholder = "A dismissable discount banner on the pricing page."
    public static let nonGoals = "What must it NOT do?"
    public static let nonGoalsPlaceholder = "Does not change the price, and does not touch checkout."
    public static let nonGoalsHint =
        "Name the tempting adjacent change that is out of scope. This is the field that prevents most accidents."
    public static let criteria = "How will we know it worked?"
    public static let criteriaPlaceholder = "the banner shows and can be dismissed"
    public static let zones = "Which risky areas does it touch?"
    public static let zonesHint = "None is a normal answer. Declaring one you do not need costs someone a real approval."
    public static let noZoneMap =
        "This board has no zone map, so there is nothing to declare. Every path here is writable inside an active task."
    public static let mode = "Is this an experiment?"
    public static let ordinary = "Ordinary work"
    public static let ordinaryHint = "Work you intend to keep. Zones open as approved, and nothing expires but the grant."
    public static let spike = "A spike"
    public static let spikeHint =
        "Runs on a spike/ branch, keeps the database schema shut whatever is approved, and carries a 7-day time box. Throwing it away is meant to cost one command."
    public static let topics = "What does it need?"
    public static let topicsHint =
        "The disciplines this task involves. Each one points the agent at its playbook; none of them blocks anything."
    public static let priority = "How urgent, next to everything else?"
    public static let qualityGate = "What check has to pass before it closes?"
    public static let qualityGateHint = "The check the close will run. It can be changed until the task closes."
    public static let autoTriage = "Auto-triage drafted answers for this spec. Nothing is applied until you choose it in the form."

    // CC-74: the title and the files a task expects to touch, as `cycle scope` sets them
    // (pow/commitcycle packages/cli/src/commands.ts, --title and --files).
    public static let taskTitle = "Title"
    public static let taskTitleHint = "One line. Unless a start names a branch, the gate names it after the title."
    public static let expectedFiles = "Which files will it touch?"
    public static let expectedFilesPlaceholder = "app/Sources/CCStudioModel/Tasks/"
    public static let expectedFilesHint =
        "One a line, from the repository's root: a folder ends with /. The board names the other open tasks on the same files, as advice, never a refusal."

    // CC-74: the amendment of the ask after the gate: the console's ScopeForm with `ask`.
    /// The states whose ask a person amends, as the console offers Amend the ask (TaskDetail.vue, canAmend).
    public static let amendStates: Set<String> = ["In Progress", "In Review"]

    /// The console's notice over the amendment.
    public static func amendLede(_ task: String) -> String {
        "\(task) was started against these answers. A change is recorded on the task with the text it replaces."
    }

    /// What a field the core could not answer whole says under what the page shows of it: why
    /// the form leaves it as the board holds it (CC-74). Never the console: the app sends none of
    /// it, and changes the rest.
    public static func leftAsItIs(_ field: TaskSpecRead.Field) -> String {
        let whole: String =
            switch field {
            case .title: "up to 300 characters, on one line"
            case .goal, .nonGoals: "up to 20,000 characters"
            case .acceptanceCriteria: "up to 100 criteria, each on one line and up to 2,000 characters"
            case .affectedZones: "up to 30 zones, each with an id CC can send"
            case .qualityGate: "up to 100 characters, on one line"
            case .topics: "up to 12 topics, each on one line and up to 100 characters"
            case .expectedFiles: "up to 200 paths, each on one line and up to 300 characters"
            }
        return "The board holds more of this than CC reads whole (\(whole)), or text shaped like a key, which CC never shows: the form leaves it as it is, and sends none of it."
    }

    /// The disciplines a task may name: the board's TOPICS (pow/commitcycle apps/api/src/store.ts).
    public static let topicChoices = [
        "product", "design", "backend", "db", "frontend", "qa", "security", "release", "docs", "changelog", "enforcement",
    ]
    /// The checks a close may run: the board's QUALITY_GATES (apps/api/src/interview/prompt.ts).
    public static let gateChoices = ["none", "visual review", "API contract check", "regression suite", "QA sign-off"]

    // Asking for access: TaskZoneApproval.vue, and `cycle request-access`.
    public static let alternative = "If you said no, what would happen instead?"
    public static let alternativePlaceholder = "the work stops until the schema question is settled"

    /// A priority's words in the form.
    public static func label(_ priority: BoardView.Priority) -> String {
        switch priority {
        case .urgent: "Urgent"
        case .high: "High"
        case .medium: "Medium"
        case .low: "Low"
        case .noPriority: "None"
        }
    }

    /// The facts a scope's confirmation sheet shows: each field it changes, under its question.
    static func facts(of scope: BoardWrite.TaskScope) -> [PageFact] {
        var facts: [PageFact] = []
        if let title = scope.title { facts.append(PageFact(label: Self.taskTitle, value: title)) }  // CC-74
        if let goal = scope.goal { facts.append(PageFact(label: Self.goal, value: goal)) }
        if let nonGoals = scope.nonGoals { facts.append(PageFact(label: Self.nonGoals, value: nonGoals.isEmpty ? "None" : nonGoals)) }
        if let criteria = scope.acceptanceCriteria {
            facts.append(PageFact(label: Self.criteria, value: criteria.isEmpty ? "None" : criteria.map { "• \($0)" }.joined(separator: "\n")))
        }
        if let zones = scope.affectedZones {
            let value = zones.isEmpty ? "None" : zones.map { "\($0.id) (\($0.mode.rawValue))" }.joined(separator: ", ")
            facts.append(PageFact(label: Self.zones, value: value))
        }
        if let mode = scope.mode { facts.append(PageFact(label: Self.mode, value: mode == .spike ? spike : ordinary)) }
        if let topics = scope.topics { facts.append(PageFact(label: Self.topics, value: topics.isEmpty ? "None" : topics.joined(separator: ", "))) }
        if let priority = scope.priority { facts.append(PageFact(label: Self.priority, value: label(priority))) }
        if let gate = scope.qualityGate { facts.append(PageFact(label: Self.qualityGate, value: gate)) }
        // CC-74
        if let files = scope.expectedFiles {
            facts.append(PageFact(label: Self.expectedFiles, value: files.isEmpty ? "None" : files.joined(separator: "\n")))
        }
        return facts
    }

    /// The facts an amendment's confirmation sheet shows (CC-74): each answer it changes, under
    /// its question.
    static func facts(of amend: BoardWrite.TaskAmend) -> [PageFact] {
        facts(of: BoardWrite.TaskScope(task: amend.task, goal: amend.goal, nonGoals: amend.nonGoals, acceptanceCriteria: amend.acceptanceCriteria))
    }
}
