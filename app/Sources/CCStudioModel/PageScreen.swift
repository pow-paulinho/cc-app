import Foundation

/// A page of the Studio at one moment: a task, a board's access requests, its zones, its
/// plans or a plan, as ``PagePresenter`` words what the core read of it. Every row opens
/// another page inside the app, or a pull request or a commit on github.com (CC-36); what the
/// page writes opens the confirmation sheet or a form, and nothing opens the console (CC-41).
/// The view lays it out and decides nothing.
public struct PageScreen: Equatable, Sendable {
    /// The place the page is of.
    public let place: Place
    /// Back, to the page under it or the room, or to the world a page opened from (CC-50).
    public var back: BackButton
    /// What the page is, over its title: 'CC-14 · Task', 'pow/cc-app · Access requests'.
    public let eyebrow: String
    /// The page's title: the first thing focus lands on, and its first heading.
    public let title: String
    /// What VoiceOver reads for the title: the eyebrow and the title, as one heading.
    public let voiceOver: String
    /// 'Updated 12 s ago', 'Updating…', 'Read 12 s ago' or 'Not read yet'; nil on a page
    /// that holds nothing of what was read: its board's key stopped working, or nothing reads it.
    public let lastRead: String?
    /// The task's state, its priority, its topics; a plan's state.
    public let chips: [Chip]
    /// One line under the title when the page is not as it should be, with at most one
    /// button: Retry, or Pair again.
    public let notice: Notice?
    /// What the page says while nothing has been read of it yet.
    public let loading: RoomLoading?
    /// What the page says in place of its sections: nothing found, or nothing in it.
    public let empty: PageEmpty?
    /// The page's parts, in reading order.
    public let sections: [PageSection]
    /// A task's Copy prompt for Claude Code and Copy branch, as the console's menu has them
    /// (CC-35): they put text on the pasteboard, and nothing else.
    public var copies: [PageCopy] = []
    /// The Board page's filter bar and stat chips, over its columns (CC-31): nil on every
    /// other page.
    public var board: BoardPageScreen? = nil
    /// What can be written from the page inside the app (CC-38): a task's Scope it… and Move
    /// to Todo, or Ask for access… Each opens a form or the confirmation sheet; none sends.
    public var actions: [ActionButton] = []
    /// The plans' page's and a plan's steps (CC-39): nil on every other page.
    public var plan: PlanControls? = nil
    /// A task's session's terminal (CC-60), its slot holding the terminal itself (CC-61): nil on every
    /// other page.
    public var terminal: SessionTerminalSlot? = nil
}

/// A button of a task's page that puts text on the pasteboard, in the console's words (CC-35).
public struct PageCopy: Equatable, Sendable, Identifiable {
    /// `prompt` or `branch`.
    public let id: String
    /// 'Copy prompt for Claude Code', 'Copy branch'.
    public let label: String
    /// What the button says once pressed, as the console's does: 'Copied'.
    public let copied: String
    /// What goes on the pasteboard.
    public let text: String
    public let voiceOver: String

    /// What pressing it does.
    public var action: StudioAction { .copy(text) }
}

/// Back: to the page under this one, or to the room.
public struct BackButton: Equatable, Sendable {
    /// 'Back'.
    public let text: String
    /// 'Back to pow/cc-app', 'Back to CC-14'.
    public let voiceOver: String
}

/// A short label beside a page's title: a state, a priority, a topic.
public struct Chip: Equatable, Sendable, Identifiable {
    public let text: String
    public let tone: PageTone
    public let voiceOver: String

    public init(text: String, tone: PageTone, voiceOver: String? = nil) {
        self.text = text
        self.tone = tone
        self.voiceOver = voiceOver ?? text
    }

    public var id: String { text }
}

/// How a chip or a mark reads: the design system's semantic colours, and two quiet ones.
public enum PageTone: String, Sendable {
    /// Primary-soft: the brand's own, for what is under way.
    case primary
    case success, warning, danger, info
    /// No colour of its own: a topic, a count.
    case neutral
}

/// What a page says in place of its sections: no such task, or a list with nothing in it.
public struct PageEmpty: Equatable, Sendable {
    public let title: String
    public let text: String
    /// The board has no such thing, or is not at its address: not a list with nothing in it.
    public let isNotFound: Bool

    public init(title: String, text: String, isNotFound: Bool = false) {
        self.title = title
        self.text = text
        self.isNotFound = isNotFound
    }
}

/// A part of a page: its heading, how many when it is a list, and what it holds.
public struct PageSection: Equatable, Sendable, Identifiable {
    /// Unique within the page.
    public let id: String
    public let title: String
    /// How many, when the part is a list: '12'.
    public let count: String?
    /// A state beside the heading: a phase that is the current one, or complete.
    public let chip: Chip?
    public let blocks: [PageBlock]

    public init(id: String, title: String, count: String? = nil, chip: Chip? = nil, blocks: [PageBlock]) {
        self.id = id
        self.title = title
        self.count = count
        self.chip = chip
        self.blocks = blocks
    }

    /// The part is prose alone, a goal or the non-goals, or the line of a part with nothing
    /// in it: drawn on the page's ground, grouped by space, with no card round it.
    public var isProse: Bool {
        blocks.allSatisfy { block in
            switch block {
            case .text, .empty: true
            default: false
            }
        }
    }
}

/// What a part of a page holds, in reading order.
public enum PageBlock: Equatable, Sendable {
    /// Prose, kept to the measure: a goal, a reason, a note's whole text.
    case text(String)
    /// Labels and their values: Branch, Owner, Plan…; a value may open a place.
    case facts([PageFact])
    /// A heading inside a part: a hand-in note's 'Done', a phase.
    case subheading(String)
    /// Rows, each with a title and its lines; a row may open a place, and a pending request
    /// carries Approve and Deny, or its console button.
    case rows([PageRow])
    /// What an empty list says.
    case empty(String)
    /// A quiet line after a list: '12 more not listed here'.
    case more(String)
    // CC-33: the controls of the audit trail, the files' history and a task's whole history.
    /// A search field, with its button when it has one: the audit trail's, the files'.
    case search(PageSearch)
    /// Choices side by side, each opening the list as it asks: the totals by kind, All
    /// history or Notable only, Most notable or Most recent.
    case choices([PageChoice])
    /// Where a list's page is, and Previous and Next: '1–25 of 120 tasks'.
    case pager(PagePager)
    /// A button that reads more of the page: Show earlier events, Show the audit record.
    case button(PageButton)
    // CC-41: an owner's administration.
    /// Changes side by side, each opening the confirmation sheet: Switch to governance, Make
    /// an invite ticket.
    case writes([DecisionButton])
    /// A form whose button proposes the change its values make: Add a member, Confirm a
    /// pairing code.
    case form(PageForm)
    // CC-64: the sessions page's Machines.
    /// A field that names an SSH host, and its Add, which keeps it on this Mac: no board's.
    case hostEntry(HostEntry)
    // CC-72: a list the core holds whole, shown a page at a time.
    /// Where a list's page is, and Previous and Next, each turning the list to its page:
    /// '31–60 of 75'.
    case listPager(ListPager)
    // CC-82: the guided setup.
    /// Text to read or paste, whole, as the console's snippets are: the setup prompt, with
    /// Copy; a file a setup wrote. Never a secret.
    case snippet(PageSnippet)
}

/// Text shown whole in a box of its own, as the console's snippets are (CC-82): the setup
/// prompt, with Copy beside it; a file a setup wrote, in the mono face, with none. Never a
/// secret: a credential the board made is shown in the sheet that made it, and nowhere else.
public struct PageSnippet: Equatable, Sendable, Identifiable {
    /// Unique within the page: `prompt`, a file's path.
    public let id: String
    /// The text, whole.
    public let text: String
    /// Whether it is code, kept to its lines in the mono face, rather than prose that wraps.
    public let isCode: Bool
    /// Copy, which puts the text on the pasteboard: nil where the console offers none.
    public let copy: PageCopy?
    /// What VoiceOver reads for the text: what it is, then the text.
    public let voiceOver: String

    public init(id: String, text: String, isCode: Bool, copy: PageCopy? = nil, voiceOver: String) {
        self.id = id
        self.text = text
        self.isCode = isCode
        self.copy = copy
        self.voiceOver = voiceOver
    }
}

/// One label and its value.
public struct PageFact: Equatable, Sendable, Identifiable {
    public let label: String
    public let value: String
    /// The place the value opens: a task's plan.
    public let place: Place?
    public let voiceOver: String

    public init(label: String, value: String, place: Place? = nil, voiceOver: String? = nil) {
        self.label = label
        self.value = value
        self.place = place
        self.voiceOver = voiceOver ?? "\(label): \(value)"
    }

    public var id: String { label }
}

/// A row of a page's list.
public struct PageRow: Equatable, Sendable, Identifiable {
    /// Unique within its list.
    public let id: String
    /// A short line over the title: a task's id, a path's status.
    public let eyebrow: String?
    public let title: String
    /// Lines under the title, in the secondary colour.
    public let lines: [String]
    /// Paths, set as code under the lines.
    public let code: [String]
    /// A state on the row's trailing edge.
    public let chip: Chip?
    /// A criterion's mark: checked by a person, declared in the hand-in (CC-51), or not yet.
    public let mark: PageMark?
    /// The row sits under the row before it: a plan item's tasks.
    public let isIndented: Bool
    public let voiceOver: String
    /// The page the row opens; nil for a row that only reads.
    public let place: Place?
    /// The row's decisions: a pending request's Approve and Deny, where the app can decide it
    /// (CC-29). Each opens the confirmation sheet; none sends anything itself.
    public let decisions: [DecisionButton]
    /// Buttons that open the row's pull requests and commits on github.com (CC-36), each a
    /// ``Place/githubLink(_:)``, in the order the row names them.
    public let links: [LinkRow]
    /// The row's forms: an active plan's item's File a task… (CC-38). Each opens its form;
    /// none sends anything itself.
    public var actions: [ActionButton] = []
    // CC-51: what the board saw, as the console tags and flags it.
    /// A second state, before the chip: the zone a file of the diff landed in.
    public var tag: Chip?
    /// The title's own tone, where the console flags the line: an item different from the ask,
    /// a claim for a criterion the task does not have. Nil: the primary text colour.
    public var titleTone: PageTone?
    // CC-72
    /// The console's card flags of the task the row shows, under its lines: PR merged, 2 PR
    /// open, Needs attention… The row's VoiceOver says them too.
    public var flags: [Chip] = []

    public init(
        id: String, eyebrow: String? = nil, title: String, lines: [String] = [], code: [String] = [], chip: Chip? = nil,
        mark: PageMark? = nil, isIndented: Bool = false, voiceOver: String, place: Place? = nil,
        decisions: [DecisionButton] = [],
        links: [LinkRow] = []
    ) {
        self.id = id
        self.eyebrow = eyebrow
        self.title = title
        self.lines = lines
        self.code = code
        self.chip = chip
        self.mark = mark
        self.isIndented = isIndented
        self.voiceOver = voiceOver
        self.place = place
        self.decisions = decisions
        self.links = links
    }
}

/// A decision's button on a row: Approve or Deny. Pressed, it proposes its write through
/// ``StudioActions/decide``, which opens the confirmation sheet.
public struct DecisionButton: Equatable, Sendable, Identifiable {
    public let text: String
    public let voiceOver: String
    public let write: ProposedWrite
    /// How the button stands among the others: Approve's and a move's primary (CC-40).
    public let emphasis: DecisionEmphasis

    public var id: String { text }

    public init(text: String, voiceOver: String, write: ProposedWrite, emphasis: DecisionEmphasis? = nil) {
        self.text = text
        self.voiceOver = voiceOver
        self.write = write
        // CC-41: a change of an owner's administration that takes something away is a destructive one.
        if emphasis == nil, case .admin(let change) = write.kind {
            self.emphasis = change.takesAway ? .danger : .outline
        } else {
            self.emphasis = emphasis ?? (write.decision == .approved ? .primary : .outline)
        }
    }
}

/// A criterion's mark.
public enum PageMark: String, Sendable {
    /// A person checked it, or the task closed with it met.
    case checked
    /// Nobody has checked it yet.
    case open
    /// The hand-in declared it, and nobody has checked it yet (CC-51).
    case declared
}
