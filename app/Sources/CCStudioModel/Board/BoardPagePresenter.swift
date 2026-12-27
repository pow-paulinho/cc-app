import CCBoardView
import Foundation

/// The Board page's words (CC-31): a paired board's lists as the core answered them, every
/// column with its count and its rows, the console's filters and its stat chips. Each row
/// opens its task's page inside the app. Read-only: nothing here moves a task, and the
/// filters are the window's own, which the core applies.
///
/// The words are the console's (pow/commitcycle apps/dashboard/src/views/Board.vue and
/// components/board/BoardColumn.vue), the page's head and its lines the Studio's.
public enum BoardPagePresenter {
    /// The page's title, and Back's name for it.
    public static let title = "Board"

    /// The Board page of a board, from what the Studio holds of it. `under`: the page or the
    /// room under it, which Back shows.
    public static func screen(_ board: BoardName, state: StudioState, under: Place, context: StudioContext) -> PageScreen {
        let held = state.views[board]
        let unheld = state.isUnheld(board) && state.core.isRunning
        let notPaired = !unheld && state.isNotPaired(board)
        let filters = state.filters(of: board)
        // CC-72: the page each column is turned to.
        let pages = state.pages(of: board)
        // A board that stopped taking the key, or that nothing reads, shows none of what was read of it.
        let list = notPaired || unheld ? nil : state.lists[board]
        let isUpdating = list.map { $0.filters != filters || ($0.pages ?? .first) != pages } ?? false
        let columns = list?.columns
        let total = list?.total ?? 0
        let active = activeCount(filters)

        var loading: RoomLoading?
        if columns == nil, !notPaired, !unheld {
            let status = list?.status ?? held?.view.status
            let reading = state.core.isRunning && [nil, .unchecked, .updating, .ok].contains(status)
            loading = RoomLoading(
                text: reading ? "Reading the tasks of \(board)…" : "Nothing has been read from \(board) yet.", isBusy: reading)
        }
        let empty =
            columns != nil && total == 0
            ? PageEmpty(title: "No tasks on \(board) yet", text: "A card lands in Triage the moment somebody files a request.")
            : nil
        let bar = list.flatMap { list -> BoardPageScreen? in
            guard list.columns != nil, total > 0 || active > 0 else { return nil }
            return self.bar(board, list: list, filters: filters, isUpdating: isUpdating, context: context)
        }
        var page = PageScreen(
            place: .board(board), back: PagePresenter.back(to: under), eyebrow: board.description, title: title,
            voiceOver: "\(board). \(title)",
            lastRead: lastRead(list, holdsNothing: notPaired || unheld, isUpdating: isUpdating, core: state.core, context: context),
            chips: [],
            notice: StudioPresenter.notice(
                board, held: held, core: state.core, unheld: unheld, asked: state.asked.contains(board), context: context),
            loading: loading, empty: empty,
            sections: columns.map { total > 0 ? sections($0, board: board, list: list, filtering: active > 0, context: context) : [] }
                ?? [])
        page.board = bar
        return page
    }

    /// 'Updating…' while the core reads the board or the lists for the filters chosen have
    /// not come, 'Updated 12 s ago' from the board's last read that worked, or 'Not read yet'.
    /// Nil on a page that holds nothing of what was read.
    static func lastRead(
        _ list: BoardList.Snapshot?, holdsNothing: Bool, isUpdating: Bool, core: StudioCore, context: StudioContext
    ) -> String? {
        if holdsNothing { return nil }
        if core.isRunning, list == nil || list?.status == .updating || isUpdating { return "Updating…" }
        guard let at = list?.lastOkAt.flatMap(PairingPresenter.date) else { return "Not read yet" }
        return "Updated \(StudioPresenter.ago(at, context: context))"
    }

    // MARK: - The filter bar

    /// How many filters narrow the lists, as the console counts them: the query, once it is
    /// more than spaces; the zone, or no zone; the owner; stuck; the topic; the plan; and a
    /// stat chip's state, or the merged chip (CC-72), which the console holds as one filter.
    public static func activeCount(_ filters: BoardList.Filters) -> Int {
        let query = filters.query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let given: [Bool] = [
            !query.isEmpty, filters.zone != nil || filters.noZone == true, filters.owner != nil, filters.stuck == true,
            filters.topic != nil, filters.plan != nil, filters.state != nil || filters.merged == true,
        ]
        return given.filter { $0 }.count
    }

    /// The console's filter bar and stat chips, from the lists the core answered.
    static func bar(
        _ board: BoardName, list: BoardList.Snapshot, filters: BoardList.Filters, isUpdating: Bool, context: StudioContext
    ) -> BoardPageScreen {
        let active = activeCount(filters)
        let total = list.total ?? 0
        let shown = list.shown ?? 0
        let options = list.options ?? BoardList.Options()
        var stuck = filters
        stuck.stuck = filters.stuck == true ? nil : true
        let summary =
            active > 0
            ? "\(number(shown, context)) of \(number(total, context)) \(total == 1 ? "task" : "tasks") shown"
            : "\(number(total, context)) \(total == 1 ? "task" : "tasks")"
        return BoardPageScreen(
            board: board, filters: filters,
            search: BoardSearch(label: "Search tasks by ID or title", placeholder: "Search by ID or title", query: filters.query ?? ""),
            pickers: pickers(filters, options: options, context: context),
            stuck: BoardToggle(text: "Stuck", voiceOver: "Stuck tasks only", isOn: filters.stuck == true, filters: stuck.normalized),
            active: active > 0 ? "\(number(active, context)) \(active == 1 ? "filter" : "filters")" : nil,
            clear: active > 0 ? BoardFilterButton(text: "Clear", voiceOver: "Clear the filters", filters: .unfiltered) : nil,
            shown: active > 0 ? "\(number(shown, context)) of \(number(total, context)) shown" : nil,
            statsLabel: "Filter by count", stats: stats(list.stats, filters: filters, active: active, context: context),
            summary: summary, isUpdating: isUpdating)
    }

    /// Zone and owner, then plan and topic while the board's tasks name one, or one is chosen:
    /// as the console offers them.
    static func pickers(_ filters: BoardList.Filters, options: BoardList.Options, context: StudioContext) -> [BoardPicker] {
        var pickers: [BoardPicker] = []

        // Zone: all, no zone declared, then each zone by its name.
        var zone = filters
        zone.zone = nil
        zone.noZone = nil
        var none = zone
        none.noZone = true
        var zoneChoices = [
            BoardChoice(id: "all", text: "All zones", filters: zone.normalized, isSelected: filters.zone == nil && filters.noZone != true),
            BoardChoice(id: "none", text: "No zone declared", filters: none.normalized, isSelected: filters.noZone == true),
        ]
        var zoneRows = options.zones.rows
        if let chosen = filters.zone, !zoneRows.contains(where: { $0.id == chosen }) {
            zoneRows.append(BoardList.ZoneOption(id: chosen))
        }
        zoneChoices += zoneRows.map { option in
            var set = zone
            set.zone = option.id
            return BoardChoice(
                id: "zone-\(option.id)", text: option.name ?? option.id, filters: set.normalized, isSelected: filters.zone == option.id)
        }
        pickers.append(picker(.zone, label: "Filter by zone", choices: zoneChoices, leftOut: options.zones.leftOut, context: context))

        // Owner: anyone, then each person.
        pickers.append(
            simple(
                .owner, label: "Filter by owner", all: "Anyone", rows: options.owners.rows.map { ($0, $0) }, chosen: filters.owner,
                leftOut: options.owners.leftOut, filters: filters, set: { $0.owner = $1 }, context: context))

        // Plan and topic, while the board's tasks name one.
        if !options.plans.rows.isEmpty || filters.plan != nil {
            let rows = options.plans.rows.map { plan in (plan.id, plan.title.map { "\(plan.id) · \($0)" } ?? plan.id) }
            pickers.append(
                simple(
                    .plan, label: "Filter by plan", all: "All plans", rows: rows, chosen: filters.plan,
                    leftOut: options.plans.leftOut, filters: filters, set: { $0.plan = $1 }, context: context))
        }
        if !options.topics.rows.isEmpty || filters.topic != nil {
            pickers.append(
                simple(
                    .topic, label: "Filter by topic", all: "All topics", rows: options.topics.rows.map { ($0, $0) },
                    chosen: filters.topic, leftOut: options.topics.leftOut, filters: filters, set: { $0.topic = $1 },
                    context: context))
        }
        return pickers
    }

    /// A picker whose first choice narrows nothing and each other sets one value: `rows` are
    /// each value and its words.
    private static func simple(
        _ kind: BoardPicker.Kind, label: String, all: String, rows: [(value: String, text: String)], chosen: String?,
        leftOut: Int, filters: BoardList.Filters, set: (inout BoardList.Filters, String?) -> Void, context: StudioContext
    ) -> BoardPicker {
        var cleared = filters
        set(&cleared, nil)
        var rows = rows
        if let chosen, !rows.contains(where: { $0.value == chosen }) { rows.append((chosen, chosen)) }
        let choices =
            [BoardChoice(id: "all", text: all, filters: cleared.normalized, isSelected: chosen == nil)]
            + rows.map { row in
                var picked = filters
                set(&picked, row.value)
                return BoardChoice(id: "\(kind.rawValue)-\(row.value)", text: row.text, filters: picked.normalized, isSelected: chosen == row.value)
            }
        return picker(kind, label: label, choices: choices, leftOut: leftOut, context: context)
    }

    private static func picker(
        _ kind: BoardPicker.Kind, label: String, choices: [BoardChoice], leftOut: Int, context: StudioContext
    ) -> BoardPicker {
        let selected = choices.first(where: \.isSelected) ?? choices[0]
        return BoardPicker(
            kind: kind, label: label, value: selected.text, isActive: selected.id != "all", choices: choices,
            more: leftOut > 0 ? "\(number(leftOut, context)) more not listed" : nil)
    }

    /// The console's stat chips: open, in review, in review with PR merged (CC-72), in
    /// progress, to do and triage, over the whole board. Open narrows nothing, and reads as
    /// chosen while nothing does; each other narrows the lists to its tasks, and pressed again
    /// lets go of them. As the console holds one stat filter, a chip pressed lets go of the
    /// other's. The merged chip counts from the board's task facts: '—' until the core has read
    /// them, and its count in the warning colour once it is more than none.
    static func stats(_ stats: BoardList.Stats?, filters: BoardList.Filters, active: Int, context: StudioContext) -> [BoardStat] {
        let chips: [(id: String, kind: StatKind, label: String, count: Int?)] = [
            ("open", .open, "open", stats?.open),
            ("in-review", .state(.inReview), "in review", stats?.inReview),
            ("merged", .merged, "in review with PR merged", stats?.merged),
            ("in-progress", .state(.inProgress), "in progress", stats?.inProgress),
            ("todo", .state(.todo), "to do", stats?.todo),
            ("triage", .state(.triage), "triage", stats?.triage),
        ]
        return chips.map { chip in
            var set = filters
            let isOn: Bool
            switch chip.kind {
            case .open:
                set.state = nil
                set.merged = nil
                isOn = active == 0
            case .state(let state):
                set.state = filters.state == state ? nil : state
                set.merged = nil
                isOn = filters.state == state
            case .merged:
                set.state = nil
                set.merged = filters.merged == true ? nil : true
                isOn = filters.merged == true
            }
            let value = chip.count.map { number($0, context) } ?? "—"
            var stat = BoardStat(
                id: chip.id, value: value, label: chip.label,
                voiceOver: chip.count == nil ? "\(chip.label), not read yet" : "\(value) \(chip.label)", isOn: isOn,
                filters: set.normalized)
            stat.isWarning = chip.kind == .merged && (chip.count ?? 0) > 0
            return stat
        }
    }

    /// What a stat chip narrows the lists to: nothing, a state, or the tasks in review whose
    /// pull requests all merged (CC-72).
    enum StatKind: Equatable {
        case open
        case state(BoardList.State)
        case merged
    }

    // MARK: - The columns

    /// The six columns, Triage to Canceled, each with its count, its rows and how many more
    /// it left out; an empty one says why it is empty, as the console's does.
    static func sections(
        _ columns: BoardList.Columns, board: BoardName, list: BoardList.Snapshot?, filtering: Bool, context: StudioContext
    ) -> [PageSection] {
        let zoneNames = Dictionary(
            (list?.options?.zones.rows ?? []).compactMap { zone in zone.name.map { (zone.id, $0) } }, uniquingKeysWith: { first, _ in first })
        return BoardList.State.allCases.map { state in
            let column = columns[state]
            var blocks: [PageBlock] = []
            if column.rows.isEmpty {
                blocks.append(.empty(filtering ? "No matches here. Nothing in this column matches the current filters." : "Nothing in \(state.rawValue). \(hint(state))"))
            } else {
                blocks.append(.rows(column.rows.map { row($0, state: state, board: board, zoneNames: zoneNames, context: context) }))
            }
            // CC-72: every row of the column, a page at a time, with the filters applied.
            if let pager = pager(column, state: state, board: board, context: context) {
                blocks.append(.listPager(pager))
            }
            return PageSection(id: "board-\(state.key)", title: state.rawValue, count: number(column.total, context), blocks: blocks)
        }
    }

    /// Where a column longer than a page is, and its Previous and Next: '31–60 of 75'. Nil
    /// while one page holds the column.
    static func pager(
        _ column: BoardView.Rows<BoardList.Row>, state: BoardList.State, board: BoardName, context: StudioContext
    ) -> ListPager? {
        ListPager.of(
            total: column.total, from: column.from ?? 0, shown: column.rows.count, size: BoardList.columnRows, noun: "tasks",
            list: state.rawValue, context: context
        ) { .column(board, state, page: $0) }
    }

    /// What has to happen for a card to arrive in an empty column, as the console says it.
    static func hint(_ state: BoardList.State) -> String {
        switch state {
        case .triage: "A card lands here the moment somebody files a request."
        case .todo: "Scoped work waits here until the gate lets it start."
        case .inProgress: "Work appears here once the gate has opened access for it."
        case .inReview: "A task lands here when its branch is handed in."
        case .done: "Closed work stays here with the audit record behind it."
        case .canceled: "Dropped work lands here, and anything it left behind is reverted."
        }
    }

    /// A task in a column: its id and priority over its title; who has it, its plan item and
    /// when it was updated; its zones and topics; its grant, In Progress; why it is stuck; and
    /// the console's card flags that apply (CC-72). It opens the task's page. VoiceOver reads it
    /// all in one, its state and its flags included.
    static func row(
        _ row: BoardList.Row, state: BoardList.State, board: BoardName, zoneNames: [String: String], context: StudioContext
    ) -> PageRow {
        let priority = PagePresenter.priority(row.priority)
        let plan = planChip(row)
        let updated = row.updatedAt.flatMap(PairingPresenter.date).map { "Updated \(StudioPresenter.ago($0, context: context))" }
        var lines = [[row.owner, plan, updated].compactMap { $0 }.joined(separator: " · ")]
        let zones = listed(row.zones, named: { zoneNames[$0] ?? $0 }, context: context)
        let topics = listed(row.topics, named: { $0 }, context: context)
        let tags = [zones.map { "Zones: \($0)" }, topics.map { "Topics: \($0)" }].compactMap { $0 }
        if !tags.isEmpty { lines.append(tags.joined(separator: " · ")) }
        let grant = row.grant.map { grantText($0, now: context.now) }
        if let grant { lines.append(grant) }
        let stuck = row.stuck.map { stuckText($0, zoneNames: zoneNames) }
        if let stuck { lines.append(stuck) }
        let flags = flags(row, state: state, now: context.now)
        // Its flags after its state, each once: a grant line that says it expired says it already.
        var spoken: [String?] = [row.id, row.title, state.rawValue]
        spoken += flags.spoken(context, besides: [grant].compactMap { $0 }).map { Optional($0) }
        spoken += [
            priority?.text, row.owner, plan.map { "plan \($0)" }, zones.map { "zones \($0)" }, topics.map { "topics \($0)" }, grant,
            stuck, updated,
        ]
        var page = PageRow(
            id: row.id, eyebrow: [row.id, priority?.text].compactMap { $0 }.joined(separator: " · "), title: row.title, lines: lines,
            chip: row.stuck == nil ? nil : Chip(text: "Stuck", tone: .warning),
            voiceOver: spoken.compactMap { $0 }.joined(separator: ", "), place: .task(board, row.id))
        page.flags = flags.chips(context)
        return page
    }

    /// The console's card flags of a task in a column (CC-72): its signals and open pull
    /// requests from the board's task facts, and, In Progress, whether its grant's time is up.
    static func flags(_ row: BoardList.Row, state: BoardList.State, now: Date) -> [TaskFlag] {
        let expires = row.grant?.state == .granted ? row.grant?.expires : nil
        return TaskFlag.of(state: state.rawValue, signals: row.signals ?? [], openPrs: row.openPrs, grantExpires: expires, now: now)
    }

    /// The task's plan item, as the console shows it: 'P-1 #10'.
    static func planChip(_ row: BoardList.Row) -> String? {
        guard let plan = row.planId, !plan.isEmpty else { return nil }
        guard let item = row.planItem, !item.isEmpty else { return plan }
        return "\(plan) #\(item)"
    }

    /// 'core, release +1': the names listed and how many more. Nil for none.
    static func listed(_ rows: BoardView.Rows<String>, named: (String) -> String, context: StudioContext) -> String? {
        guard !rows.rows.isEmpty else { return nil }
        let names = rows.rows.map(named).joined(separator: ", ")
        return rows.leftOut > 0 ? "\(names) +\(number(rows.leftOut, context))" : names
    }

    /// A task In Progress's grant, as the room words it.
    static func grantText(_ grant: BoardList.Grant, now: Date) -> String {
        switch grant.state {
        case .unread: StudioPresenter.grant(.unread, now: now).text
        case .noGrant: StudioPresenter.grant(.noGrant, now: now).text
        case .granted: StudioPresenter.grant(.granted(expires: grant.expires, zones: .init(rows: [])), now: now).text
        }
    }

    /// Why a task is stuck, in one line.
    static func stuckText(_ stuck: BoardList.Stuck, zoneNames: [String: String]) -> String {
        let zone = stuck.zone.map { zoneNames[$0] ?? $0 } ?? "a zone"
        switch stuck.why {
        case .spec:
            let missing = (stuck.missing ?? []).map(words)
            return missing.isEmpty ? "Stuck · its spec is not complete" : "Stuck · missing its \(joined(missing))"
        case .zone: return "Stuck · declares \(zone), which the zone map does not hold"
        case .approval: return "Stuck · waits on the owner of \(zone) to approve access"
        case .grant: return "Stuck · no grant behind it"
        }
    }

    /// A spec answer's words.
    static func words(_ field: BoardList.SpecField) -> String {
        switch field {
        case .goal: "goal"
        case .nonGoals: "non-goals"
        case .acceptanceCriteria: "acceptance criteria"
        case .affectedZones: "declared zones"
        }
    }

    /// 'a', 'a and b', 'a, b and c'.
    static func joined(_ words: [String]) -> String {
        guard words.count > 1, let last = words.last else { return words.first ?? "" }
        return "\(words.dropLast().joined(separator: ", ")) and \(last)"
    }

    // MARK: - The ways in

    /// The room's link to the Board page: '12 tasks · Board', or 'Board' until the board's
    /// counts are read. Nil once the board's key stopped working.
    public static func roomLink(_ board: BoardName, view: BoardView.Snapshot?, notPaired: Bool, context: StudioContext) -> LinkRow? {
        guard !notPaired else { return nil }
        guard let total = total(view) else { return LinkRow(text: title, voiceOver: "\(title) of \(board)", place: .board(board)) }
        let count = "\(number(total, context)) \(total == 1 ? "task" : "tasks")"
        return LinkRow(text: "\(count) · \(title)", voiceOver: "\(count). \(title)", place: .board(board))
    }

    /// The menu's row for the Board page of a board: 'Board · 12 tasks', or 'Board' until the
    /// board's counts are read.
    public static func menuRow(_ board: BoardName, view: BoardView.Snapshot?, context: StudioContext) -> MenuRow {
        guard let total = total(view) else {
            return MenuRow(text: title, voiceOver: "\(title) of \(board)", action: .open(.board(board)))
        }
        let count = "\(number(total, context)) \(total == 1 ? "task" : "tasks")"
        return MenuRow(text: "\(title) · \(count)", voiceOver: "\(title) of \(board), \(count)", action: .open(.board(board)))
    }

    /// Every task the board holds in its six states, as its view counts them.
    static func total(_ view: BoardView.Snapshot?) -> Int? {
        guard let counts = view?.counts else { return nil }
        return counts.triage + counts.todo + counts.inProgress + counts.inReview + counts.done + counts.canceled
    }

    static func number(_ value: Int, _ context: StudioContext) -> String {
        StudioPresenter.number(value, context)
    }
}

extension BoardList.State {
    /// The state's key, as the lists' columns and a view's counts have it.
    public var key: String {
        switch self {
        case .triage: "triage"
        case .todo: "todo"
        case .inProgress: "in_progress"
        case .inReview: "in_review"
        case .done: "done"
        case .canceled: "canceled"
        }
    }
}
