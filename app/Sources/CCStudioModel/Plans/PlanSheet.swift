import Foundation

// What a plan's form or its editor shows (CC-39), as one screen the macOS view lays out and
// decides nothing of: its title and lede, the facts of what it is about, its groups of fields,
// each with its buttons, the board's preview of a change, a status line, and its buttons.
// Every text field holds what the person typed, sent as they typed it.

/// A plan's form or editor at one moment.
public struct PlanSheetScreen: Equatable, Sendable {
    /// 'New plan from Markdown', 'Change P-2'.
    public let title: String
    /// What it does, and what it does not.
    public let lede: String
    /// What it is about, as the page read it: the plan, the task.
    public let facts: [PageFact]
    /// The fields, in groups: a form's one, or the editor's plan and each phase.
    public let groups: [PlanFieldGroup]
    /// A line or two: sign in, what the last write came to, the board's words.
    public let status: WriteSheetStatus?
    /// The button that goes on: Review and apply, Create, Propose. Nil when there is none.
    public let primary: PlanSheetButton?
    /// The buttons beside it: Back to editing.
    public let secondary: [PlanSheetButton]
    /// Cancel, or Close.
    public let cancel: String
    /// Whether it waits on the core: a read, a preview, or the confirmation sheet over it.
    public let isBusy: Bool
    /// What VoiceOver reads as the status changes.
    public let voiceOver: String

    public init(
        title: String, lede: String, facts: [PageFact] = [], groups: [PlanFieldGroup], status: WriteSheetStatus? = nil,
        primary: PlanSheetButton?, secondary: [PlanSheetButton] = [], cancel: String = "Cancel", isBusy: Bool = false
    ) {
        self.title = title
        self.lede = lede
        self.facts = facts
        self.groups = groups
        self.status = status
        self.primary = primary
        self.secondary = secondary
        self.cancel = cancel
        self.isBusy = isBusy
        voiceOver = status.map { [$0.text, $0.detail].compactMap { $0 }.joined(separator: " ") } ?? ""
    }
}

/// A group of fields, under a heading: the editor's plan, or one of its phases.
public struct PlanFieldGroup: Equatable, Sendable, Identifiable {
    public let id: String
    /// Nil for a form's one group.
    public let heading: String?
    public let fields: [PlanFieldRow]
    /// The group's buttons: Add an item, Remove this phase.
    public let buttons: [PlanSheetButton]
    /// Lines under the heading that only read: the board's preview of a change.
    public let lines: [String]

    public init(id: String, heading: String? = nil, fields: [PlanFieldRow] = [], buttons: [PlanSheetButton] = [], lines: [String] = []) {
        self.id = id
        self.heading = heading
        self.fields = fields
        self.buttons = buttons
        self.lines = lines
    }
}

/// One field.
public struct PlanFieldRow: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        /// One line of text.
        case line
        /// Several lines: Markdown, a summary, a list one per line.
        case text
        /// One of these, by value.
        case choice([PlanChoice])
        /// On or off: its value is "on" or "off".
        case toggle
    }

    /// What `PlanSheetViewModel.set` names it by.
    public let id: String
    public let label: String
    /// What the person typed or chose.
    public let value: String
    public let placeholder: String
    public let kind: Kind
    /// Why it cannot be sent as it is: past the board's limit, or empty where the board needs words.
    public let error: String?
    /// The field's buttons: an item's Move up, Move down, Remove.
    public let buttons: [PlanSheetButton]
    /// The row sits under the one before it: an item under its phase.
    public let isIndented: Bool
    public let voiceOver: String

    public init(
        id: String, label: String, value: String, placeholder: String = "", kind: Kind = .line, error: String? = nil,
        buttons: [PlanSheetButton] = [], isIndented: Bool = false, voiceOver: String? = nil
    ) {
        self.id = id
        self.label = label
        self.value = value
        self.placeholder = placeholder
        self.kind = kind
        self.error = error
        self.buttons = buttons
        self.isIndented = isIndented
        self.voiceOver = voiceOver ?? label
    }
}

/// A choice of a choice field.
public struct PlanChoice: Equatable, Sendable, Identifiable, Hashable {
    public let value: String
    public let text: String

    public init(value: String, text: String) {
        self.value = value
        self.text = text
    }

    public var id: String { value }
}

/// A button of a form or the editor, and what it does.
public struct PlanSheetButton: Equatable, Sendable, Identifiable {
    public let text: String
    public let voiceOver: String
    public let action: PlanSheetAction
    public let isEnabled: Bool

    public init(text: String, voiceOver: String? = nil, action: PlanSheetAction, isEnabled: Bool = true) {
        self.text = text
        self.voiceOver = voiceOver ?? text
        self.action = action
        self.isEnabled = isEnabled
    }

    public var id: String { "\(action)" }
}

/// What a button of a form or the editor does.
public enum PlanSheetAction: Hashable, Sendable {
    /// A form's write: proposed to the confirmation sheet.
    case submit
    /// The editor: ask the board what the change does.
    case review
    /// The editor: the change, with the choices, proposed to the confirmation sheet.
    case apply
    /// The editor: back from the preview to the fields.
    case backToEditing
    /// The editor: read the plan's body again, after a read that failed.
    case readAgain
    case addPhase
    case removePhase(Int)
    case addItem(phase: Int)
    case removeItem(phase: Int, item: Int)
    /// Moves an item up or down within its phase, or past its end into the phase before or after.
    case moveItem(phase: Int, item: Int, by: Int)
}

/// What a form's or the editor's view draws and what its controls do: the app's model, or a
/// catalog fixture held in one state.
@MainActor
public protocol PlanSheetViewModel: AnyObject {
    var screen: PlanSheetScreen { get }
    /// A field changed: what the person typed or chose.
    func set(_ field: String, to value: String)
    func perform(_ action: PlanSheetAction)
    /// Cancel, Escape or Close: nothing is sent.
    func cancel()
    var onChange: (@MainActor () -> Void)? { get set }
}

/// Checks of what a person typed against the board's limits: the app never cuts what they wrote.
/// Each length is counted as the core and the board count it, in UTF-16 code units (CC-87): a
/// character outside the first plane, as most emoji, counts two.
enum PlanText {
    /// The text with spaces at its ends dropped: what the board reads of it.
    static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Why `text` cannot go: nil when it can.
    static func problem(_ text: String, max: Int, required: Bool, what: String) -> String? {
        let words = trimmed(text)
        if required && words.isEmpty { return "\(what) needs words." }
        if text.utf16.count > max {
            return "\(what) is \(text.utf16.count) characters: the board takes \(max) at most. CC cuts nothing you wrote."
        }
        return nil
    }

    /// A text field's lines, one per line, empty ones dropped.
    static func lines(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: true).map { trimmed(String($0)) }.filter { !$0.isEmpty }
    }

    /// Why a list of lines cannot go: nil when it can.
    static func linesProblem(_ text: String, max: Int, rows: Int, what: String) -> String? {
        let lines = lines(text)
        if lines.count > rows { return "\(what): \(lines.count) lines, and the board takes \(rows) at most." }
        if let long = lines.first(where: { $0.utf16.count > max }) {
            return "\(what): a line is \(long.utf16.count) characters, and the board takes \(max) at most. CC cuts nothing you wrote."
        }
        return nil
    }
}
