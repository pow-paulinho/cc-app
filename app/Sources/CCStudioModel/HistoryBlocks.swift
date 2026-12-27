import Foundation

// The controls of the pages of CC-33, as ``PageBlock`` holds them: a search, choices, a
// pager and a button. Each one opens a place or asks for more of the page, and decides
// nothing on the board: every one reads.

/// A search field: what it asks for, what it says while empty, and its button when it has
/// one. The view keeps what is typed, and opens ``place(for:)`` on Return or the button.
public struct PageSearch: Equatable, Sendable {
    /// What the search asks for.
    public enum Target: Equatable, Sendable {
        /// The audit trail by task id or title, from this query.
        case audit(BoardName, AuditQuery)
        /// A file's or a folder's history, on this board.
        case file(BoardName)
    }

    public let target: Target
    /// What VoiceOver reads for the field: 'Search tasks with history'.
    public let label: String
    /// What the field says while empty: 'Search task or title'.
    public let placeholder: String
    /// What the field holds as the page opens: the search the page shows.
    public let text: String
    /// The button beside the field, 'Why?'; nil where Return alone sends it.
    public let button: String?

    /// The longest search the board takes, in UTF-16 code units as the core counts them:
    /// the core sends no more of it.
    public static let searchAtMost = 100
    /// The longest path the core sends, in UTF-16 code units.
    public static let pathAtMost = 300

    public init(target: Target, label: String, placeholder: String, text: String = "", button: String? = nil) {
        self.target = target
        self.label = label
        self.placeholder = placeholder
        self.text = text
        self.button = button
    }

    /// The place the search opens for what was typed, trimmed: the audit trail's first page
    /// for that search, an empty one clearing it; a path's history, nothing for no path.
    public func place(for typed: String) -> Place? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        switch target {
        case .audit(let board, let query):
            var asked = query.first
            asked.search = text.cut(toUTF16: Self.searchAtMost)
            return .audit(board, asked)
        case .file(let board):
            guard !text.isEmpty else { return nil }
            return .file(board, text.cut(toUTF16: Self.pathAtMost))
        }
    }
}

/// One of a set of choices side by side: a total that filters, an order. Pressed, it opens
/// the list as it asks; the one shown is selected, and one that would show nothing is off.
public struct PageChoice: Equatable, Sendable, Identifiable {
    public let id: String
    public let label: String
    /// A count before the label: '3 blocks'.
    public let count: String?
    /// The mark's tone, for the totals: blocks and reverts warn, refusals danger.
    public let tone: PageTone?
    public let isSelected: Bool
    /// The place it opens; nil where it would show nothing, which leaves it off.
    public let place: Place?
    public let voiceOver: String

    public init(
        id: String, label: String, count: String? = nil, tone: PageTone? = nil, isSelected: Bool, place: Place?,
        voiceOver: String? = nil
    ) {
        self.id = id
        self.label = label
        self.count = count
        self.tone = tone
        self.isSelected = isSelected
        self.place = place
        self.voiceOver = voiceOver ?? [count, label].compactMap { $0 }.joined(separator: " ")
    }
}

/// Where a list's page is, and the pages around it: '1–25 of 120 tasks', Previous and Next.
public struct PagePager: Equatable, Sendable {
    /// '1–25 of 120 tasks'.
    public let label: String
    /// The page before; nil on the first.
    public let previous: Place?
    /// The page after; nil on the last.
    public let next: Place?
    /// CC-73: of a list a page shows a page of, what Previous and Next ask in place of a place:
    /// the core shows the page before or after. Nil on the first page, or the last, and for a
    /// list whose pages are places.
    public let showPrevious: StudioAction?
    public let showNext: StudioAction?

    public init(label: String, previous: Place?, next: Place?) {
        self.label = label
        self.previous = previous
        self.next = next
        showPrevious = nil
        showNext = nil
    }

    /// CC-73: the pager of a list a page shows a page of.
    public init(label: String, showPrevious: StudioAction?, showNext: StudioAction?) {
        self.label = label
        previous = nil
        next = nil
        self.showPrevious = showPrevious
        self.showNext = showNext
    }
}

/// A button that reads more of a page, and says it is reading: 'Show earlier events', then
/// 'Loading…' until the read is over.
public struct PageButton: Equatable, Sendable {
    public let label: String
    /// What it asks for, pressed.
    public let action: StudioAction
    /// The read it asks for is under way: the button says so and asks nothing more.
    public let isBusy: Bool
    public let voiceOver: String

    public init(label: String, action: StudioAction, isBusy: Bool = false, voiceOver: String? = nil) {
        self.label = label
        self.action = action
        self.isBusy = isBusy
        self.voiceOver = voiceOver ?? label
    }
}

extension String {
    /// The string cut to at most `max` UTF-16 code units, as the core counts a text's
    /// length, and never inside a character: what the core takes whole.
    func cut(toUTF16 max: Int) -> String {
        guard utf16.count > max else { return self }
        var kept = ""
        var units = 0
        for character in self {
            units += character.utf16.count
            guard units <= max else { break }
            kept.append(character)
        }
        return kept
    }
}
