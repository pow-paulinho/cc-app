import CCBoardView
import Foundation

// The Board page (CC-31): a paired board as the console's board lists it, every task by its
// state, narrowed by the console's filters. Its columns are the page's sections, in
// ``PageScreen/sections``, each a page of 30 rows at a time, with Previous and Next where the
// column holds more (CC-72); what the page has beyond any other is here, in
// ``PageScreen/board``: the console's filter bar and its stat chips. The view lays them out;
// every control hands the filters it sets, or the page it turns to, to the model, which writes
// nothing.

/// The Board page's filter bar and stat chips, as ``BoardPagePresenter`` words them.
public struct BoardPageScreen: Equatable, Sendable {
    public let board: BoardName
    /// The filters chosen, which every control here starts from.
    public let filters: BoardList.Filters
    /// The search field.
    public let search: BoardSearch
    /// Zone and owner, then plan and topic while the board's tasks name one: each as the
    /// console offers it, its first choice narrowing nothing.
    public let pickers: [BoardPicker]
    /// Stuck: on, the stuck tasks only.
    public let stuck: BoardToggle
    /// '2 filters', while any filter narrows the lists.
    public let active: String?
    /// Clear, while any filter narrows the lists.
    public let clear: BoardFilterButton?
    /// '4 of 12 shown', while any filter narrows the lists.
    public let shown: String?
    /// What VoiceOver calls the stat chips, together: 'Filter by count'.
    public let statsLabel: String
    /// The stat chips: the board's counts, which are filters too.
    public let stats: [BoardStat]
    /// What VoiceOver says as the lists change under the filters: '4 of 12 tasks shown'.
    public let summary: String
    /// The answer for the filters chosen has not come yet: the columns are the last one's.
    public let isUpdating: Bool

    /// The filters with the search field's text as the query: cut to what the core takes,
    /// and none once it is empty.
    public func searching(_ text: String) -> BoardList.Filters {
        var filters = filters
        filters.query = text
        return filters.normalized
    }
}

/// The search field: what it says while empty, and what VoiceOver calls it.
public struct BoardSearch: Equatable, Sendable {
    /// 'Search tasks by ID or title'.
    public let label: String
    /// 'Search by ID or title'.
    public let placeholder: String
    /// The text typed, as the filters hold it.
    public let query: String
}

/// One of the console's choices of a filter: zone, owner, plan or topic.
public struct BoardPicker: Equatable, Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable {
        case zone, owner, plan, topic
    }

    public let kind: Kind
    /// What VoiceOver calls it: 'Filter by zone'.
    public let label: String
    /// The choice it shows: 'All zones', or the one chosen.
    public let value: String
    /// A choice that narrows the lists is chosen.
    public let isActive: Bool
    /// Its choices, the one that narrows nothing first, each with the filters it sets.
    public let choices: [BoardChoice]
    /// 'N more not listed', when the board's tasks name more than the core lists.
    public let more: String?

    public var id: Kind { kind }
}

/// One choice of a picker, with the filters choosing it sets.
public struct BoardChoice: Equatable, Sendable, Identifiable {
    /// Unique within its picker.
    public let id: String
    public let text: String
    public let filters: BoardList.Filters
    public let isSelected: Bool
}

/// The Stuck button, which the console draws as a toggle.
public struct BoardToggle: Equatable, Sendable {
    /// 'Stuck'.
    public let text: String
    /// 'Stuck tasks only'.
    public let voiceOver: String
    public let isOn: Bool
    /// The filters a press sets: the stuck filter turned over.
    public let filters: BoardList.Filters
}

/// Clear, which narrows nothing any more.
public struct BoardFilterButton: Equatable, Sendable {
    /// 'Clear'.
    public let text: String
    /// 'Clear the filters'.
    public let voiceOver: String
    public let filters: BoardList.Filters
}

/// A stat chip: a count of the whole board, whatever the filters, which narrows the lists to
/// its tasks when pressed, as the console's does.
public struct BoardStat: Equatable, Sendable, Identifiable {
    /// 'open', 'in-review', 'merged' (CC-72), 'in-progress', 'todo' or 'triage'.
    public let id: String
    /// '12', or '—' until the board's tasks have been read: the merged chip's until its task
    /// facts have been read (CC-72).
    public let value: String
    /// 'open', 'in review', 'in review with PR merged', 'in progress', 'to do', 'triage'.
    public let label: String
    /// '12 open'.
    public let voiceOver: String
    /// It narrows the lists now, as the console marks it.
    public let isOn: Bool
    /// The filters a press sets.
    public let filters: BoardList.Filters
    // CC-72
    /// The count is drawn in the warning colour, as the console draws the merged chip's while
    /// it counts any task.
    public var isWarning = false
}
