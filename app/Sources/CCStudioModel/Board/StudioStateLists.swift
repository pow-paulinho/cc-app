import CCBoardView
import Foundation

// CC-72: a list the core holds whole, shown a page at a time: each column of the Board page, 30
// rows a page, and the lists of the access requests', the zones' and the plans' pages, and a
// plan's phases and items. Previous and Next turn a list to its page; the core answers with that
// page from what it holds, and reads nothing more of the board for it.

/// A list turned to one of its pages: what Previous and Next of a list do.
public enum ListTurn: Hashable, Sendable {
    /// The Board page's column of `state` on `board`, at its page `page`, from 0.
    case column(BoardName, BoardList.State, page: Int)
    /// The list of the page at `place`: its access requests, its zones, its plans, or a plan's
    /// phases and items, at its page `page`, from 0.
    case list(Place, page: Int)
}

/// Where a list's page is, and its Previous and Next: '31–60 of 75'.
public struct ListPager: Equatable, Sendable {
    /// '31–60 of 75', 'Items 61–120 of 150'.
    public let label: String
    /// What VoiceOver says of where the list is: 'In Progress, tasks 31 to 60 of 75'.
    public let voiceOver: String
    /// The page before; nil on the first.
    public let previous: ListTurn?
    /// The page after; nil on the last.
    public let next: ListTurn?

    public init(label: String, voiceOver: String, previous: ListTurn?, next: ListTurn?) {
        self.label = label
        self.voiceOver = voiceOver
        self.previous = previous
        self.next = next
    }

    /// What VoiceOver says of Previous or Next: 'Previous page. In Progress, tasks 31 to 60 of 75'.
    public func voiceOver(of step: String) -> String {
        "\(step) page. \(voiceOver)"
    }

    /// The pager of a list of `total` rows whose page holds `shown` from the row after `from`,
    /// `size` a page, as the core pages it: nil while one page holds them all. `turn` makes the
    /// turn to a page; `noun` names the rows, 'tasks'; `list` names the list, for VoiceOver.
    static func of(
        total: Int, from: Int, shown: Int, size: Int, noun: String, list: String, context: StudioContext,
        turn: (Int) -> ListTurn
    ) -> ListPager? {
        guard total > shown, size > 0 else { return nil }
        let page = from / size
        let first = StudioPresenter.number(from + 1, context)
        let last = StudioPresenter.number(from + shown, context)
        let all = StudioPresenter.number(total, context)
        return ListPager(
            label: shown == 0 ? "None of \(all)" : "\(first)–\(last) of \(all)",
            voiceOver: shown == 0 ? "\(list), none of \(all) \(noun)" : "\(list), \(noun) \(first) to \(last) of \(all)",
            previous: page > 0 ? turn(page - 1) : nil, next: from + shown < total ? turn(page + 1) : nil)
    }
}

extension StudioState {
    /// The page each column of a board's Board page is turned to: every first page until a
    /// person turns one.
    public func pages(of board: BoardName) -> BoardList.Pages {
        boardPages[board] ?? .first
    }

    /// The page a page's list is turned to, from 0: its first until a person turns it.
    public func listPage(of place: Place) -> Int {
        place.page.flatMap { listPages[$0] } ?? 0
    }

    /// A person turned a list to one of its pages, with Previous or Next: the core is asked for
    /// that page, and the page held stays shown, as being read again, until it answers. A list
    /// whose page the stack no longer holds is not turned.
    public mutating func turn(_ turn: ListTurn) {
        switch turn {
        case .column(let board, let state, let page):
            guard stack.contains(.board(board)) else { return }
            var pages = pages(of: board)
            pages[state] = page
            boardPages[board] = pages == .first ? nil : pages
        case .list(let place, let page):
            guard let address = place.page, stack.contains(where: { $0.page == address }) else { return }
            let page = max(page, 0)
            guard page != listPage(of: place) else { return }
            listPages[address] = page > 0 ? page : nil
            // What was read of the page stays until the core answers for the page turned to.
            markUpdating(address)
        }
    }

    /// Lets go of the pages the lists of pages no longer in the stack were turned to.
    mutating func forgetListPages() {
        let open = Set(stack.compactMap(\.page))
        listPages = listPages.filter { open.contains($0.key) }
        boardPages = boardPages.filter { stack.contains(.board($0.key)) }
    }
}

extension PagePresenter {
    /// Where a plan's page of phases and items is among the plan's pages, and its Previous and
    /// Next: 'Items 61–120 of 150 · page 2 of 3'.
    static func itemPager(_ pages: PageView.ItemPages, plan: PageView.Plan, board: BoardName, context: StudioContext) -> ListPager {
        let shown = plan.phases.rows.reduce(0) { $0 + $1.items.rows.count }
        let page = "page \(StudioPresenter.number(pages.at + 1, context)) of \(StudioPresenter.number(pages.of, context))"
        let first = StudioPresenter.number(pages.from + 1, context)
        let last = StudioPresenter.number(pages.from + shown, context)
        let all = StudioPresenter.number(pages.items, context)
        let place = Place.plan(board, plan.id)
        return ListPager(
            label: shown == 0 ? page.uppercasedFirst : "Items \(first)–\(last) of \(all) · \(page)",
            voiceOver: shown == 0 ? "\(plan.id), \(page)" : "\(plan.id), items \(first) to \(last) of \(all), \(page)",
            previous: pages.at > 0 ? .list(place, page: pages.at - 1) : nil,
            next: pages.at + 1 < pages.of ? .list(place, page: pages.at + 1) : nil)
    }

    /// CC-72: the rows of a page of the zone map, as the core pages it (core/PROTOCOL.md, page.view).
    public static let zoneRows = 60
}
