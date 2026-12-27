import Foundation

// The board's lists (CC-31), as core/PROTOCOL.md describes them under "The board's lists":
// a paired board as the console's board lists it, every column's rows with its count, the
// console's filters applied in the core, its stat chips and each filter's choices, all from
// what the core's reader already holds. The data only, with no core: CCCoreLink makes this the
// `board.list` method, and CCStudioModel's presenter draws the Board page from it.

/// The board's lists: what `board.list` answers. CCCoreLink makes this the `board.list` method.
public enum BoardList: Sendable {
    /// The board's six task states, in the order the lists draw their columns.
    public enum State: String, Codable, Sendable, CaseIterable, Hashable {
        case triage = "Triage"
        case todo = "Todo"
        case inProgress = "In Progress"
        case inReview = "In Review"
        case done = "Done"
        case canceled = "Canceled"
    }

    /// The spec's four answers, in the gate's order.
    public enum SpecField: String, Codable, Sendable, CaseIterable, Hashable {
        case goal
        case nonGoals = "non_goals"
        case acceptanceCriteria = "acceptance_criteria"
        case affectedZones = "affected_zones"
    }

    /// Why a task is stuck: its spec, a zone off the zone map, a high-risk zone whose access
    /// request waits on its owner, or no grant behind a task In Progress.
    public enum StuckReason: String, Codable, Sendable, CaseIterable, Hashable {
        case spec, zone, approval, grant
    }

    /// What the lists narrow to: every filter given narrows with the others, and an empty
    /// string or `false` narrows nothing. A zone and no zone at once the core refuses.
    public struct Filters: Codable, Sendable, Equatable, Hashable {
        /// Text the task's id and title, together, hold: case and diacritics aside.
        public var query: String?
        /// The tasks that declare this zone.
        public var zone: String?
        /// The tasks that declare no zone.
        public var noZone: Bool?
        /// The tasks of one person, as the lists name them.
        public var owner: String?
        /// The tasks that declare this topic.
        public var topic: String?
        /// The tasks in this plan.
        public var plan: String?
        /// The stuck tasks.
        public var stuck: Bool?
        /// The tasks in one state, as a stat chip narrows them.
        public var state: State?

        public init(
            query: String? = nil, zone: String? = nil, noZone: Bool? = nil, owner: String? = nil, topic: String? = nil,
            plan: String? = nil, stuck: Bool? = nil, state: State? = nil
        ) {
            self.query = query
            self.zone = zone
            self.noZone = noZone
            self.owner = owner
            self.topic = topic
            self.plan = plan
            self.stuck = stuck
            self.state = state
        }

        /// No filter at all.
        public static let unfiltered = Filters()

        /// The same filters as the core echoes them back and the app compares them: an empty
        /// choice, and `false`, left out; no zone in place of a zone when both are given; the
        /// query cut to what the core takes, and kept as typed otherwise, its spaces too.
        public var normalized: Filters {
            func chosen(_ value: String?) -> String? { value?.isEmpty == false ? value : nil }
            var query = self.query ?? ""
            if query.utf16.count > BoardList.queryLength {
                // Never inside a character.
                var cut = ""
                var units = 0
                for character in query {
                    units += character.utf16.count
                    guard units <= BoardList.queryLength else { break }
                    cut.append(character)
                }
                query = cut
            }
            let noZone = self.noZone == true ? true : nil
            return Filters(
                query: chosen(query), zone: noZone == true ? nil : chosen(zone), noZone: noZone, owner: chosen(owner),
                topic: chosen(topic), plan: chosen(plan), stuck: stuck == true ? true : nil, state: state)
        }

        enum CodingKeys: String, CodingKey {
            case query, zone, owner, topic, plan, stuck, state
            case noZone = "no_zone"
        }
    }

    /// Why a row is stuck: the zone it names, or the spec's answers it lacks.
    public struct Stuck: Codable, Sendable, Equatable, Hashable {
        public var why: StuckReason
        public var zone: String?
        public var missing: [SpecField]?

        public init(why: StuckReason, zone: String? = nil, missing: [SpecField]? = nil) {
            self.why = why
            self.zone = zone
            self.missing = missing
        }
    }

    /// A task In Progress's grant, as the reader last read it.
    public struct Grant: Codable, Sendable, Equatable, Hashable {
        public enum State: String, Codable, Sendable, CaseIterable, Hashable {
            case unread
            case noGrant = "none"
            case granted
        }

        public var state: State
        /// When it ends: compare it with the clock, as a past expiry is shown as it is.
        public var expires: String?

        public init(state: State, expires: String? = nil) {
            self.state = state
            self.expires = expires
        }
    }

    /// One task in a column.
    public struct Row: Codable, Sendable, Equatable {
        public var id: String
        public var title: String
        public var priority: BoardView.Priority
        /// Who has it, as the console names a person: `unassigned` when nobody.
        public var owner: String
        public var planId: String?
        public var planItem: String?
        /// The zones it declares, at most 3, and how many more.
        public var zones: BoardView.Rows<String>
        /// Its topics, at most 2, and how many more.
        public var topics: BoardView.Rows<String>
        public var updatedAt: String?
        public var stuck: Stuck?
        /// Only on a task In Progress.
        public var grant: Grant?

        public init(
            id: String, title: String, priority: BoardView.Priority = .noPriority, owner: String = "unassigned",
            planId: String? = nil, planItem: String? = nil, zones: BoardView.Rows<String> = .init(rows: []),
            topics: BoardView.Rows<String> = .init(rows: []), updatedAt: String? = nil, stuck: Stuck? = nil,
            grant: Grant? = nil
        ) {
            self.id = id
            self.title = title
            self.priority = priority
            self.owner = owner
            self.planId = planId
            self.planItem = planItem
            self.zones = zones
            self.topics = topics
            self.updatedAt = updatedAt
            self.stuck = stuck
            self.grant = grant
        }

        enum CodingKeys: String, CodingKey {
            case id, title, priority, owner, zones, topics, stuck, grant
            case planId = "plan_id"
            case planItem = "plan_item"
            case updatedAt = "updated_at"
        }
    }

    /// The stat chips' counts, over the whole board whatever the filters.
    public struct Stats: Codable, Sendable, Equatable {
        /// Every task not Done nor Canceled.
        public var open: Int
        public var inReview: Int
        public var inProgress: Int
        public var todo: Int
        public var triage: Int

        public init(open: Int = 0, inReview: Int = 0, inProgress: Int = 0, todo: Int = 0, triage: Int = 0) {
            self.open = open
            self.inReview = inReview
            self.inProgress = inProgress
            self.todo = todo
            self.triage = triage
        }

        enum CodingKeys: String, CodingKey {
            case open, todo, triage
            case inReview = "in_review"
            case inProgress = "in_progress"
        }
    }

    /// Each column's rows, at most 30, and how many it left out.
    public struct Columns: Codable, Sendable, Equatable {
        public var triage: BoardView.Rows<Row>
        public var todo: BoardView.Rows<Row>
        public var inProgress: BoardView.Rows<Row>
        public var inReview: BoardView.Rows<Row>
        public var done: BoardView.Rows<Row>
        public var canceled: BoardView.Rows<Row>

        public init(
            triage: BoardView.Rows<Row> = .init(rows: []), todo: BoardView.Rows<Row> = .init(rows: []),
            inProgress: BoardView.Rows<Row> = .init(rows: []), inReview: BoardView.Rows<Row> = .init(rows: []),
            done: BoardView.Rows<Row> = .init(rows: []), canceled: BoardView.Rows<Row> = .init(rows: [])
        ) {
            self.triage = triage
            self.todo = todo
            self.inProgress = inProgress
            self.inReview = inReview
            self.done = done
            self.canceled = canceled
        }

        /// The column of one state.
        public subscript(state: State) -> BoardView.Rows<Row> {
            switch state {
            case .triage: triage
            case .todo: todo
            case .inProgress: inProgress
            case .inReview: inReview
            case .done: done
            case .canceled: canceled
            }
        }

        enum CodingKeys: String, CodingKey {
            case triage, todo, done, canceled
            case inProgress = "in_progress"
            case inReview = "in_review"
        }
    }

    /// A zone a filter can choose: its name once the core has read the zone map.
    public struct ZoneOption: Codable, Sendable, Equatable, Hashable {
        public var id: String
        public var name: String?

        public init(id: String, name: String? = nil) {
            self.id = id
            self.name = name
        }
    }

    /// A plan a filter can choose: its title once the core has read the plans.
    public struct PlanOption: Codable, Sendable, Equatable, Hashable {
        public var id: String
        public var title: String?

        public init(id: String, title: String? = nil) {
            self.id = id
            self.title = title
        }
    }

    /// Each filter's choices: what the board's tasks use, whatever the filters.
    public struct Options: Codable, Sendable, Equatable {
        public var zones: BoardView.Rows<ZoneOption>
        public var owners: BoardView.Rows<String>
        public var topics: BoardView.Rows<String>
        public var plans: BoardView.Rows<PlanOption>

        public init(
            zones: BoardView.Rows<ZoneOption> = .init(rows: []), owners: BoardView.Rows<String> = .init(rows: []),
            topics: BoardView.Rows<String> = .init(rows: []), plans: BoardView.Rows<PlanOption> = .init(rows: [])
        ) {
            self.zones = zones
            self.owners = owners
            self.topics = topics
            self.plans = plans
        }
    }

    /// One board's lists. `total`, `shown`, `stats`, `columns` and `options` are nil until
    /// the board's tasks have been read once.
    public struct Snapshot: Codable, Sendable, Equatable {
        /// `tenant/repo`.
        public var board: String
        public var status: BoardView.Status
        public var lastOkAt: String?
        /// The filters the lists were made with, as the request sent them.
        public var filters: Filters
        /// The tasks the board holds in its six states.
        public var total: Int?
        /// Those the filters keep.
        public var shown: Int?
        public var stats: Stats?
        public var columns: Columns?
        public var options: Options?

        public init(
            board: String, status: BoardView.Status, lastOkAt: String? = nil, filters: Filters = .unfiltered, total: Int? = nil,
            shown: Int? = nil, stats: Stats? = nil, columns: Columns? = nil, options: Options? = nil
        ) {
            self.board = board
            self.status = status
            self.lastOkAt = lastOkAt
            self.filters = filters
            self.total = total
            self.shown = shown
            self.stats = stats
            self.columns = columns
            self.options = options
        }

        enum CodingKeys: String, CodingKey {
            case board, status, filters, total, shown, stats, columns, options
            case lastOkAt = "last_ok_at"
        }
    }

    /// The core's answer: the lists and their revision, or only the revision when the app
    /// holds it already.
    public struct Answer: Codable, Sendable, Equatable {
        public var board: String
        public var revision: String
        public var list: Snapshot?
        public var unchanged: Bool?

        public init(board: String, revision: String, list: Snapshot? = nil, unchanged: Bool? = nil) {
            self.board = board
            self.revision = revision
            self.list = list
            self.unchanged = unchanged
        }
    }

    /// The lists the window asks the core for: a board, with the filters a person chose.
    public struct Address: Hashable, Sendable {
        /// `tenant/repo`.
        public var board: String
        public var filters: Filters

        public init(board: String, filters: Filters = .unfiltered) {
            self.board = board
            self.filters = filters
        }
    }

    /// The most rows one column lists.
    public static let columnRows = 30
    /// The longest query the core takes, in UTF-16 code units: find's.
    public static let queryLength = Find.queryLength
}
