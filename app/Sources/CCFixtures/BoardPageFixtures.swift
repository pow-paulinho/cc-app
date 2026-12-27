import CCBoardView
import CCStudioModel
import Foundation

/// The Board page (CC-31) in each state the task names, with fixture data: loading; every
/// column read, filters off; filters on, by text and owner, by stuck, by a stat chip, and
/// matching nothing; a board with no tasks; a column cut at 30 with long titles; a board that
/// cannot be reached; and one whose key stopped working. Each is the Studio's, with the Board
/// page open over its board's room, at the fixtures' clock. Foundation only, so that the
/// tests on Linux read the same lists as the pictures.
///
/// The lists are what the core would answer for each state's filters: built here from one
/// board's tasks, by the same rules the core applies (core/src/board/list.ts), which the
/// core's own tests pin. The presenter's tests read them; they test the core no more.
public enum BoardPageFixtures {
    public static let board = StudioFixtures.commitcycle

    /// The states the page is drawn in, in order.
    public static let stateNames = [
        "loading", "content", "filtered", "stuck", "stat-chip", "no-matches", "no-tasks", "long", "unreachable", "not-paired",
    ]

    /// Every state, by name, in the order the catalog draws them.
    public static var named: [(name: String, state: StudioState)] {
        stateNames.map { ($0, state($0)) }
    }

    /// The filters each state has chosen.
    public static func filters(_ name: String) -> BoardList.Filters {
        switch name {
        case "filtered": BoardList.Filters(query: "zone", owner: "agent")
        case "stuck": BoardList.Filters(stuck: true)
        case "stat-chip": BoardList.Filters(state: .inProgress)
        case "no-matches": BoardList.Filters(query: "wombat", topic: "design")
        default: .unfiltered
        }
    }

    /// The Board page in a named state.
    public static func state(_ name: String) -> StudioState {
        let filters = filters(name)
        let tasks = name == "no-tasks" ? [] : name == "long" ? longTasks() : self.tasks()
        var view = StudioFixtures.commitcycleView()
        view.counts = counts(tasks)
        var read = -12.0
        switch name {
        case "unreachable":
            read = -4 * 60
            view = StudioFixtures.commitcycleView(
                status: .unreachable, message: "Could not reach dash.commitcycle.com: this Mac could not look up its address.", read: read)
            view.counts = counts(tasks)
        case "not-paired":
            view = StudioFixtures.commitcycleView(
                status: .notPaired, message: "pow/commitcycle no longer accepts this Mac's key.", read: -12 * 60)
        default:
            break
        }
        var state = StudioFixtures.read([view, StudioFixtures.ccAppView()], showing: board)
        state.open(.board(board))
        state.filter(board, filters)
        switch name {
        case "loading":
            state.receive(BoardList.Snapshot(board: board.description, status: .updating, filters: filters))
        case "not-paired":
            state.receive(list(tasks, filters: filters, status: .notPaired, read: -12 * 60))
        case "unreachable":
            state.receive(list(tasks, filters: filters, status: .unreachable, read: read))
        default:
            state.receive(list(tasks, filters: filters, read: read))
        }
        return state
    }

    // MARK: - The board's tasks

    /// One task, a card of the board, as the fixtures hold it: its state, its row, and what a filter reads of it.
    public struct Card: Sendable {
        public var state: BoardList.State
        public var row: BoardList.Row
        public var zones: [String]
        public var topics: [String]
        public var created: TimeInterval

        public init(_ state: BoardList.State, _ row: BoardList.Row, zones: [String] = [], topics: [String] = [], created: TimeInterval = 0) {
            self.state = state
            self.row = row
            self.zones = zones
            self.topics = topics
            self.created = created
        }
    }

    static func iso(_ seconds: TimeInterval) -> String { StudioFixtures.iso(seconds) }

    static func task(
        _ state: BoardList.State, _ id: String, _ title: String, priority: BoardView.Priority = .noPriority, owner: String = "agent",
        plan: (String, String)? = nil, zones: [String] = [], topics: [String] = [], updated: TimeInterval, stuck: BoardList.Stuck? = nil,
        grant: BoardList.Grant? = nil
    ) -> Card {
        Card(
            state,
            BoardList.Row(
                id: id, title: title, priority: priority, owner: owner, planId: plan?.0, planItem: plan?.1,
                zones: BoardView.Rows(rows: Array(zones.prefix(3)), leftOut: max(zones.count - 3, 0)),
                topics: BoardView.Rows(rows: Array(topics.prefix(2)), leftOut: max(topics.count - 2, 0)), updatedAt: iso(updated),
                stuck: stuck, grant: grant),
            zones: zones, topics: topics, created: updated)
    }

    /// pow/commitcycle's tasks: every state, people, zones, topics and plans, some stuck.
    public static func tasks() -> [Card] {
        [
            task(.triage, "CC-1452", "Show who decided a request on its card", owner: "paulo", topics: ["design"], updated: -40 * 60),
            task(.triage, "CC-1455", "Export the board as one Markdown file", owner: "unassigned", updated: -3 * 3600),
            task(.triage, "CC-1458", "A zone's owner can hand it to someone else", owner: "paulo", updated: -26 * 3600),
            task(
                .todo, "CC-1444", "The zone map lists who owns each path", priority: .urgent, plan: ("P-3", "8"), zones: ["schema"],
                topics: ["backend"], updated: -5 * 3600),
            task(
                .todo, "CC-1446", "Grants say when they end, in the drawer", priority: .high, plan: ("P-3", "9"), topics: ["frontend"],
                updated: -7 * 3600, stuck: BoardList.Stuck(why: .spec, missing: [.nonGoals, .acceptanceCriteria])),
            task(
                .todo, "CC-1447", "Write the schema for the review notes", priority: .high, zones: ["schema", "contracts"],
                topics: ["backend"], updated: -9 * 3600, stuck: BoardList.Stuck(why: .approval, zone: "schema")),
            task(.todo, "CC-1449", "Search finds a task by its plan item", owner: "paulo", topics: ["frontend"], updated: -30 * 3600),
            task(
                .todo, "CC-1450", "Move the old zone names to the new map", zones: ["legacy"], topics: ["backend"], updated: -50 * 3600,
                stuck: BoardList.Stuck(why: .zone, zone: "legacy")),
            task(
                .inProgress, "CC-1431", "Show a zone's risk in the task drawer", priority: .high, plan: ("P-3", "7"), zones: ["schema"],
                topics: ["frontend", "design"], updated: -20 * 60, grant: BoardList.Grant(state: .granted, expires: iso(3 * 3600 + 12 * 60))),
            task(
                .inProgress, "CC-1428", "Answer access requests from the review page", plan: ("P-3", "4"), zones: ["contracts"],
                topics: ["frontend"], updated: -2 * 3600, grant: BoardList.Grant(state: .granted, expires: iso(-25 * 60))),
            task(
                .inProgress, "CC-1440", "The gate's refusal names the field it checked", topics: ["backend"], updated: -6 * 3600,
                stuck: BoardList.Stuck(why: .grant), grant: BoardList.Grant(state: .noGrant)),
            task(
                .inReview, "CC-1419", "Keep the board's filters in the address", topics: ["frontend"], updated: -2 * 3600),
            task(.inReview, "CC-1425", "Hand-in notes keep their headings in review", owner: "paulo", topics: ["frontend"], updated: -26 * 60),
            task(.done, "CC-1417", "Plans show their phases in order", plan: ("P-3", "2"), topics: ["frontend"], updated: -4 * 3600),
            task(.done, "CC-1412", "The audit trail names who closed a task", topics: ["backend"], updated: -28 * 3600),
            task(.done, "CC-1409", "A zone's paths are matched as globs", zones: ["enforcement"], topics: ["backend"], updated: -60 * 3600),
            task(.done, "CC-1401", "The board's first release", owner: "paulo", plan: ("P-1", "14"), updated: -200 * 3600),
            task(.canceled, "CC-1398", "Draw the board as a timeline", owner: "paulo", topics: ["design"], updated: -90 * 3600),
        ]
    }

    /// A board whose Done column runs past 30 and whose titles, zones and topics run to the
    /// reader's caps.
    public static func longTasks() -> [Card] {
        let titles = [
            "Make the gate's refusal name the field it checked, the value it found there and the rule that refused it, in one sentence",
            "Keep every capture of the board's columns, light and dark, at the narrowest and the widest the console draws them today",
            "Explain, beside each zone of the map, which paths it holds, who owns it, and what a person asks for to write inside of it",
        ].map(StudioFixtures.asRead)
        let zones = ["schema", "contracts", "enforcement", "brand", "release"]
        let topics = ["frontend", "backend", "design", "qa"]
        let done = (0..<75).map { index in
            task(
                .done, "CC-\(14_000 + index)", titles[index % titles.count], owner: "a-person-with-a-long-address-at-the-company",
                plan: ("P-12", "\(140 + index)"), zones: zones, topics: topics, updated: Double(-(index + 1) * 3_600))
        }
        let working = (0..<3).map { index in
            task(
                .inProgress, "CC-\(14_099 + index)", titles[(index + 1) % titles.count], priority: .urgent, plan: ("P-12", "\(141 + index)"),
                zones: zones, topics: topics, updated: Double(-(index + 1) * 600),
                grant: BoardList.Grant(state: .granted, expires: iso(Double((index + 1) * 26 * 3600))))
        }
        return working + done
    }

    // MARK: - The lists, as the core makes them

    /// The board's counts in its view, from its tasks.
    static func counts(_ tasks: [Card]) -> BoardView.Counts {
        func count(_ state: BoardList.State) -> Int { tasks.filter { $0.state == state }.count }
        return BoardView.Counts(
            triage: count(.triage), todo: count(.todo), inProgress: count(.inProgress), inReview: count(.inReview), done: count(.done),
            canceled: count(.canceled))
    }

    /// Whether the filters keep a task, as the core's do.
    static func keeps(_ task: Card, _ filters: BoardList.Filters) -> Bool {
        if let state = filters.state, task.state != state { return false }
        if let query = filters.query?.lowercased().trimmingCharacters(in: .whitespaces), !query.isEmpty,
            !"\(task.row.id) \(task.row.title)".lowercased().contains(query)
        {
            return false
        }
        if filters.noZone == true, !task.zones.isEmpty { return false }
        if let zone = filters.zone, !task.zones.contains(zone) { return false }
        if let owner = filters.owner, task.row.owner != owner { return false }
        if let topic = filters.topic, !task.topics.contains(topic) { return false }
        if let plan = filters.plan, task.row.planId != plan { return false }
        if filters.stuck == true, task.row.stuck == nil { return false }
        return true
    }

    /// The lists the core would answer for `filters`, read `read` seconds before the clock.
    public static func list(
        _ tasks: [Card], filters: BoardList.Filters, status: BoardView.Status = .ok, read: TimeInterval = -12
    ) -> BoardList.Snapshot {
        let kept = tasks.filter { keeps($0, filters) }
        func column(_ state: BoardList.State) -> BoardView.Rows<BoardList.Row> {
            var rows = kept.filter { $0.state == state }
            switch state {
            case .triage: rows.sort { $0.created < $1.created }
            case .todo:
                let rank: [BoardView.Priority: Int] = [.urgent: 0, .high: 1, .medium: 2, .low: 3, .noPriority: 4]
                rows.sort { (rank[$0.row.priority] ?? 4, $0.created) < (rank[$1.row.priority] ?? 4, $1.created) }
            default: rows.sort { $0.created > $1.created }
            }
            return BoardView.Rows(rows: rows.prefix(BoardList.columnRows).map(\.row), leftOut: max(rows.count - BoardList.columnRows, 0))
        }
        let open = tasks.filter { ![.done, .canceled].contains($0.state) }
        func sorted(_ values: [String]) -> [String] { Array(Set(values)).sorted() }
        let zoneNames = ["schema": "Database schema", "contracts": "Shared contracts", "enforcement": "Enforcement layers", "brand": "Brand and design system"]
        let planTitles = ["P-3": "Zones a person can read at a glance", "P-1": "The board's first release", "P-12": "The long plan"]
        return BoardList.Snapshot(
            board: board.description, status: status, lastOkAt: iso(read), filters: filters, total: tasks.count, shown: kept.count,
            stats: BoardList.Stats(
                open: open.count, inReview: open.filter { $0.state == .inReview }.count,
                inProgress: open.filter { $0.state == .inProgress }.count, todo: open.filter { $0.state == .todo }.count,
                triage: open.filter { $0.state == .triage }.count),
            columns: BoardList.Columns(
                triage: column(.triage), todo: column(.todo), inProgress: column(.inProgress), inReview: column(.inReview),
                done: column(.done), canceled: column(.canceled)),
            options: BoardList.Options(
                zones: BoardView.Rows(rows: sorted(tasks.flatMap(\.zones)).map { BoardList.ZoneOption(id: $0, name: zoneNames[$0]) }),
                owners: BoardView.Rows(rows: sorted(tasks.map(\.row.owner))),
                topics: BoardView.Rows(rows: sorted(tasks.flatMap(\.topics))),
                plans: BoardView.Rows(rows: sorted(tasks.compactMap(\.row.planId)).map { BoardList.PlanOption(id: $0, title: planTitles[$0]) })))
    }
}
