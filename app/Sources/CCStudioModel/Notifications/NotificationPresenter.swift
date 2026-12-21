import CCBoardView
import Foundation

/// What to notify, from the reader's views and nothing else: no read of its own, no second
/// cursor. Given each board's view, the ledger of what was seen, the settings and the clock,
/// it says what to post now, what to schedule, what to take back, and the ledger after.
///
/// - A pending access request notifies once, keyed by the board and its id.
/// - A hand-in notifies once per stay In Review: a task notifies when it is In Review and
///   was not at the last view the app saw, which the ledger keeps across restarts. The view
///   carries no time a task entered In Review, and its `updated_at` moves on any edit, so a
///   hand-in is keyed by the task and the time the app first saw it there this time.
/// - A grant notifies once per expiry, keyed by the task and `grant.expires`: 15 minutes
///   before the earliest of the grant's and its zones' expiries, scheduled ahead; at once
///   when that is closer than 15 minutes as it is first seen; never once it has passed. A
///   new expiry moves the one scheduled, and a task that leaves In Progress takes it back.
/// - A board's first read, with nothing kept for it, records what is pending and In Review
///   as seen and notifies none of it.
/// - At most five requests and hand-ins of a board notify from one read, then one summary
///   that opens the board's room: at a launch, '4 more on pow/cc-app since you last opened CC'.
/// - A kind turned off for a board notifies nothing from the next read: its requests and
///   hand-ins are recorded as seen, and its grants' scheduled notifications taken back.
///
/// The lists are capped, but each carries the ids of up to 100 more rows it left out: a new
/// item there notifies too, and an item missing from a list that names every row is gone.
/// One missing from a list that does not is kept, for 30 days from when it was first seen.
public enum NotificationPresenter {
    /// The most requests and hand-ins of one board that notify from one read; the rest are one
    /// summary.
    public static let atMostPerRead = 5
    /// How long before a grant ends its notification shows: 15 minutes.
    public static let grantLead: TimeInterval = 15 * 60
    /// How long an item missing from a list that does not name every row is kept: 30 days
    /// from when it was first seen.
    public static let keptWhileUnnamed: TimeInterval = 30 * 24 * 60 * 60

    /// A notification to show at a time.
    public struct Scheduled: Equatable, Sendable {
        public let notification: CCNotification
        public let at: Date

        public init(_ notification: CCNotification, at: Date) {
            self.notification = notification
            self.at = at
        }
    }

    /// What one decision does: in this order, take back, post, schedule; and the ledger after.
    public struct Decision: Equatable, Sendable {
        public var cancel: [String] = []
        public var post: [CCNotification] = []
        public var schedule: [Scheduled] = []
        public var ledger: NotificationLedger
        /// The boards whose requests and tasks In Review this decision read, both: the next
        /// read of each is not its launch's.
        public var decided: Set<BoardName> = []

        public init(ledger: NotificationLedger) {
            self.ledger = ledger
        }

        /// Whether it hands the notification center nothing.
        public var isEmpty: Bool { cancel.isEmpty && post.isEmpty && schedule.isEmpty }
    }

    /// The decision for each board's view. `launching`: the boards not read yet since the app
    /// started, whose summary says 'since you last opened CC'. `registered`: the grants'
    /// identifiers scheduled since the app started, so that one the ledger holds as scheduled
    /// is handed to the center again at a launch, and only then.
    public static func decide(
        _ views: [BoardName: BoardView.Snapshot], ledger: NotificationLedger, settings: NotificationSettings,
        launching: Set<BoardName>, registered: Set<String>, now: Date
    ) -> Decision {
        // Whole seconds: what the ledger keeps reads back the same.
        let now = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
        var decision = Decision(ledger: ledger)
        for board in views.keys.sorted() {
            guard let view = views[board], view.requests != nil || view.inReview != nil || view.inProgress != nil else {
                continue
            }
            var part = BoardDecision(
                board: board, record: ledger.boards[board.description] ?? NotificationLedger.Board(), settings: settings,
                launching: launching.contains(board), registered: registered, now: now)
            part.read(view)
            decision.cancel += part.cancel
            decision.post += part.post
            decision.schedule += part.schedule
            decision.ledger.boards[board.description] = part.record
            // A read under way can bring one list before the other: the launch lasts until both.
            if view.requests != nil, view.inReview != nil { decision.decided.insert(board) }
        }
        return decision
    }

    // MARK: - The words

    /// 'Access request on pow/cc-app · REQ-12: write to schema'. It opens the board's access requests.
    public static func request(_ board: BoardName, id: String, row: BoardView.AccessRequest?) -> CCNotification {
        CCNotification(
            id: "request|\(board)|\(id)", kind: .requests, board: board, title: "Access request on \(board)",
            body: row.map { "\(id): \($0.mode.rawValue) to \($0.zoneId)" } ?? id, place: .requests(board))
    }

    /// 'CC-123 is in review · Make the timing tests deterministic'. It opens the task's page.
    public static func handIn(_ board: BoardName, id: String, title: String?, since: Date) -> CCNotification {
        CCNotification(
            id: "hand-in|\(board)|\(id)|\(Int(since.timeIntervalSince1970))", kind: .handIns, board: board,
            title: "\(id) is in review", subtitle: board.description, body: title ?? "", place: .task(board, id))
    }

    /// 'Grant ends in 15 minutes · CC-123 · Its title'. It opens the task's page.
    public static func grant(_ board: BoardName, id: String, title: String, minutes: Int) -> CCNotification {
        CCNotification(
            id: grantID(board, id), kind: .grants, board: board,
            title: minutes == 1 ? "Grant ends in 1 minute" : "Grant ends in \(minutes) minutes", subtitle: board.description,
            body: title.isEmpty ? id : "\(id) · \(title)", place: .task(board, id))
    }

    /// '4 more on pow/cc-app since you last opened CC', at a launch, or '4 more on pow/cc-app'.
    /// It opens the board's room.
    public static func summary(_ board: BoardName, count: Int, launch: Bool, now: Date) -> CCNotification {
        CCNotification(
            id: "summary|\(board)|\(Int(now.timeIntervalSince1970))", kind: nil, board: board,
            title: launch ? "\(count) more on \(board) since you last opened CC" : "\(count) more on \(board)",
            place: .room(board))
    }

    /// The identifier of a task's grant notification: the same for every expiry, so that a
    /// new one moves the one scheduled, and a cancel finds it.
    public static func grantID(_ board: BoardName, _ task: String) -> String {
        "grant|\(board)|\(task)"
    }

    /// A grant's key, its `expires`, or its earliest zone's when it has none, and the earliest
    /// of all its expiries, when it shows any.
    static func expiry(_ expires: String?, _ zones: BoardView.Rows<BoardView.GrantZone>) -> (key: String, date: Date)? {
        let times = ([expires] + zones.rows.map(\.expires)).compactMap { text in
            text.flatMap { text in PairingPresenter.date(text).map { (text: text, date: $0) } }
        }
        guard let earliest = times.min(by: { $0.date < $1.date }) else { return nil }
        let key = expires.flatMap { PairingPresenter.date($0) == nil ? nil : $0 } ?? earliest.text
        return (key, earliest.date)
    }
}

/// One board's part of a decision.
private struct BoardDecision {
    let board: BoardName
    var record: NotificationLedger.Board
    let settings: NotificationSettings
    let launching: Bool
    let registered: Set<String>
    let now: Date
    var cancel: [String] = []
    var post: [CCNotification] = []
    var schedule: [NotificationPresenter.Scheduled] = []
    /// The board's new requests and hand-ins, in the lists' order: newest first.
    private var fresh: [CCNotification] = []

    init(
        board: BoardName, record: NotificationLedger.Board, settings: NotificationSettings, launching: Bool,
        registered: Set<String>, now: Date
    ) {
        self.board = board
        self.record = record
        self.settings = settings
        self.launching = launching
        self.registered = registered
        self.now = now
    }

    mutating func read(_ view: BoardView.Snapshot) {
        if let list = view.requests { readRequests(list) }
        if let list = view.inReview { readInReview(list) }
        let most = NotificationPresenter.atMostPerRead
        post += fresh.prefix(most)
        if fresh.count > most {
            post.append(NotificationPresenter.summary(board, count: fresh.count - most, launch: launching, now: now))
        }
        if let list = view.inProgress { readGrants(list) }
    }

    /// Each pending request not seen before notifies, unless this is the first read of the
    /// board's requests or the kind is off; each is recorded as seen either way.
    private mutating func readRequests(_ list: BoardView.Rows<BoardView.AccessRequest>) {
        let first = record.requests == nil
        var seen = record.requests ?? [:]
        let ids = list.rows.map(\.id) + (list.leftOutIds ?? [])
        let rows = Dictionary(list.rows.map { ($0.id, $0) }, uniquingKeysWith: { earlier, _ in earlier })
        for id in ids where seen[id] == nil {
            seen[id] = now
            guard !first, settings.isOn(.requests, for: board) else { continue }
            fresh.append(NotificationPresenter.request(board, id: id, row: rows[id]))
        }
        record.requests = kept(seen, named: Set(ids), namesEveryRow: list.namesEveryRow)
    }

    /// Each task In Review that was not at the last view notifies, unless this is the first
    /// read of the board's tasks or the kind is off; each is recorded as seen either way, with
    /// the time it was first seen there, and forgotten once it leaves.
    private mutating func readInReview(_ list: BoardView.Rows<BoardView.ReviewTask>) {
        let first = record.inReview == nil
        var seen = record.inReview ?? [:]
        let ids = list.rows.map(\.id) + (list.leftOutIds ?? [])
        let titles = Dictionary(list.rows.map { ($0.id, $0.title) }, uniquingKeysWith: { earlier, _ in earlier })
        for id in ids where seen[id] == nil {
            seen[id] = now
            guard !first, settings.isOn(.handIns, for: board) else { continue }
            fresh.append(NotificationPresenter.handIn(board, id: id, title: titles[id], since: now))
        }
        record.inReview = kept(seen, named: Set(ids), namesEveryRow: list.namesEveryRow)
    }

    /// What is kept of the items seen: those the list names, and, while it does not name every
    /// row, those first seen within 30 days, which may lie beyond what it names.
    private func kept(_ seen: [String: Date], named: Set<String>, namesEveryRow: Bool) -> [String: Date] {
        seen.filter { id, first in
            named.contains(id) || (!namesEveryRow && now.timeIntervalSince(first) < NotificationPresenter.keptWhileUnnamed)
        }
    }

    /// Each listed task's grant: scheduled 15 minutes before its earliest expiry, posted at
    /// once when that is closer, never once it has passed; moved when the expiry changes,
    /// taken back when the task holds no grant or leaves In Progress.
    private mutating func readGrants(_ list: BoardView.Rows<BoardView.InProgressTask>) {
        let on = settings.isOn(.grants, for: board)
        let lead = NotificationPresenter.grantLead
        let listed = Set(list.rows.map(\.id))
        let named = listed.union(list.leftOutIds ?? [])
        for row in list.rows {
            let id = NotificationPresenter.grantID(board, row.id)
            let held = record.grants[row.id]
            let pending = held.map { $0.fires > now } ?? false
            let end: (key: String, date: Date)
            switch row.grant {
            case .unread:
                // Not read yet: what was decided stands.
                continue
            case .noGrant:
                drop(row.id)
                continue
            case .granted(let expires, let zones):
                guard let found = NotificationPresenter.expiry(expires, zones) else {
                    drop(row.id)
                    continue
                }
                end = found
            }
            guard on else {
                // Off: what is scheduled is taken back. One that showed is kept, so that
                // turning the kind on again does not show it again.
                if pending { drop(row.id) }
                continue
            }
            if let held, held.expires == end.key {
                // Decided already. At a launch, one still to show is handed to the center
                // again, in place of the one it holds.
                if pending, !registered.contains(id) {
                    schedule.append(.init(notice(row, minutes: Int(lead / 60)), at: held.fires))
                }
                continue
            }
            let left = end.date.timeIntervalSince(now)
            if left <= 0 {
                // Past: it never notifies.
                drop(row.id)
            } else if left <= lead {
                if pending { cancel.append(id) }
                record.grants[row.id] = NotificationLedger.Grant(expires: end.key, fires: now)
                // To the nearest minute, and 1 at least: a grant set to end in 10 minutes reads 10.
                post.append(notice(row, minutes: max(1, Int((left / 60).rounded()))))
            } else {
                let fires = end.date.addingTimeInterval(-lead)
                record.grants[row.id] = NotificationLedger.Grant(expires: end.key, fires: fires)
                // In place of the one scheduled under the task's identifier, if any.
                schedule.append(.init(notice(row, minutes: Int(lead / 60)), at: fires))
            }
        }
        // A task no longer listed: still In Progress when the list names it beyond its rows;
        // gone when the list names every row; else kept, for 30 days after it showed.
        for (task, held) in record.grants where !named.contains(task) {
            if list.namesEveryRow || now.timeIntervalSince(held.fires) > NotificationPresenter.keptWhileUnnamed {
                drop(task)
            }
        }
    }

    private func notice(_ row: BoardView.InProgressTask, minutes: Int) -> CCNotification {
        NotificationPresenter.grant(board, id: row.id, title: row.title, minutes: minutes)
    }

    /// Forgets a task's grant, and takes back its notification if it is still to show.
    private mutating func drop(_ task: String) {
        guard let held = record.grants.removeValue(forKey: task) else { return }
        if held.fires > now { cancel.append(NotificationPresenter.grantID(board, task)) }
    }
}
