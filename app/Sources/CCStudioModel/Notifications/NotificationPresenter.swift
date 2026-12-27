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
/// - A grant notifies once per end, keyed by the task and the end it announces: the earliest
///   of the grant's and its zones' expiries still ahead. 15 minutes before it, scheduled
///   ahead; at once when that is closer than 15 minutes as it is first seen; never once every
///   expiry has passed. A new earliest end moves the one scheduled, under the same identifier:
///   a renewal, a zone added that ends sooner, a zone renewed. Once the end announced passes,
///   the next one ahead, the grant's own, has a notification of its own. A task that leaves
///   In Progress takes it back.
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
///
/// What happened (CC-32):
///
/// - Each of the board's events the view lists, a request decided or a task closed, sent
///   back, paused or canceled, is announced once, keyed by its kind, its task and the time the
///   board wrote on it; never when the board wrote it before the app first read the board,
///   which stands for its pairing, or more than ``catchUp`` before now. They count with the
///   requests and hand-ins in the five a read notifies, after them, newest first.
/// - A grant expired is announced once per end: the grant's own `expires`, as the view gives
///   it, as the board writes no event when a grant ends. Scheduled at that end while it is
///   ahead; at once when it passed within ``catchUp`` and after the first read; a renewal moves
///   the one scheduled, and a task that leaves In Progress, or holds no grant, takes it back.
///   Not counted in the five: each shows.
/// - A kind turned off records what it sees as seen, and takes back what it scheduled, so that
///   turning it on again announces nothing that happened while it was off.
///
/// The questions of the sessions the person started (CC-67), from this Mac's sessions as the core
/// reports them, are in QuestionNotifications.swift.
public enum NotificationPresenter {
    /// The most requests and hand-ins of one board that notify from one read; the rest are one
    /// summary.
    public static let atMostPerRead = 5
    /// How long before a grant ends its notification shows: 15 minutes.
    public static let grantLead: TimeInterval = 15 * 60
    /// How long an item missing from a list that does not name every row is kept: 30 days
    /// from when it was first seen.
    public static let keptWhileUnnamed: TimeInterval = 30 * 24 * 60 * 60
    /// How long ago something may have happened on a board and still be announced (CC-32): 30
    /// minutes. CC-7's catch-up announces, at a launch, what came while CC was closed, as far as
    /// the reader reaches: for the board's events, the 15 minutes its feed reads back at a
    /// launch, and as much again for the board's own writes that land late, its janitor's
    /// pauses among them, and for a window that kept the feed from being read.
    public static let catchUp: TimeInterval = 30 * 60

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
    ///
    /// `sent`: the decisions this Mac sent (CC-37), which the ledger keeps as its own: the
    /// board's event for one is recorded as seen and not announced.
    ///
    /// `sessions`: this Mac's sessions as the core reported them last, while it runs, whose
    /// questions notify (CC-67); nil reads none of them, and keeps what the ledger holds of them.
    public static func decide(
        _ views: [BoardName: BoardView.Snapshot], ledger: NotificationLedger, settings: NotificationSettings,
        launching: Set<BoardName>, registered: Set<String>, now: Date, sent: [SentWrite] = [], sessions: Sessions? = nil
    ) -> Decision {
        // Whole seconds: what the ledger keeps reads back the same.
        let now = wholeSeconds(now)
        var decision = Decision(ledger: ledger)
        // This Mac's own decisions first, on every board it sent one to, read or not. Each is
        // handed over once: the notifier passes only those it has not passed before.
        for write in sent where now.timeIntervalSince(write.at) <= catchUp {
            var record = decision.ledger.boards[write.board.description] ?? NotificationLedger.Board()
            let at = wholeSeconds(write.at)
            if (record.mine[write.key] ?? .distantPast) < at { record.mine[write.key] = at }
            decision.ledger.boards[write.board.description] = record
        }
        for board in views.keys.sorted() {
            guard let view = views[board],
                view.requests != nil || view.inReview != nil || view.inProgress != nil || view.events != nil
            else { continue }
            var part = BoardDecision(
                board: board, record: decision.ledger.boards[board.description] ?? NotificationLedger.Board(), settings: settings,
                launching: launching.contains(board), registered: registered, now: now)
            part.read(view)
            decision.cancel += part.cancel
            decision.post += part.post
            decision.schedule += part.schedule
            decision.ledger.boards[board.description] = part.record
            // A read under way can bring one list before the other: the launch lasts until both.
            if view.requests != nil, view.inReview != nil { decision.decided.insert(board) }
        }
        if let sessions { readQuestions(sessions, into: &decision, settings: settings, now: now) }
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

    /// What happened, in one line, in the board's words (CC-32). A decision: 'Access approved on
    /// pow/cc-app · CC-12: write on The core', which opens the board's access requests, where
    /// the request decided is listed. A task: 'CC-12 was closed · Its title', under the board's
    /// name, which opens the task's page.
    public static func event(_ board: BoardName, _ event: BoardView.Event) -> CCNotification {
        let id = "event|\(board)|\(eventKey(event))"
        let kind = kind(of: event.kind)
        func decision(_ word: String) -> CCNotification {
            var what = event.taskId
            if let mode = event.mode, let zone = event.zoneName { what += ": \(mode.rawValue) on \(zone)" }
            return CCNotification(
                id: id, kind: kind, board: board, title: "Access \(word) on \(board)", body: what, place: .requests(board))
        }
        func task(_ words: String) -> CCNotification {
            CCNotification(
                id: id, kind: kind, board: board, title: "\(event.taskId) \(words)", subtitle: board.description,
                body: event.taskTitle ?? "", place: .task(board, event.taskId))
        }
        switch event.kind {
        case .approved: return decision("approved")
        case .denied: return decision("denied")
        case .closed: return task("was closed")
        case .sentBack: return task("was sent back")
        case .paused: return task("was paused")
        case .canceled: return task("was canceled")
        }
    }

    /// 'Grant expired · CC-123 · Its title', under the board's name (CC-32). It opens the task's
    /// page.
    public static func expired(_ board: BoardName, id: String, title: String) -> CCNotification {
        CCNotification(
            id: expiredID(board, id), kind: .expired, board: board, title: "Grant expired", subtitle: board.description,
            body: title.isEmpty ? id : "\(id) · \(title)", place: .task(board, id))
    }

    /// The kind of notification that announces what an event says happened.
    public static func kind(of event: BoardView.EventKind) -> NotificationKind {
        switch event {
        case .approved, .denied: .decided
        case .closed: .closed
        case .sentBack: .sentBack
        case .paused: .paused
        case .canceled: .canceled
        }
    }

    /// What tells one of the board's events from another: what happened, the task and the time
    /// the board wrote on it, as it wrote it. Ids and a time only.
    public static func eventKey(_ event: BoardView.Event) -> String {
        "\(event.kind.rawValue)|\(event.taskId)|\(event.t)"
    }

    /// The identifier of a task's grant expired: the same for every end, so that a renewal
    /// moves the one scheduled, and a cancel finds it.
    public static func expiredID(_ board: BoardName, _ task: String) -> String {
        "expired|\(board)|\(task)"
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

    /// The end a grant's notification announces: the earliest of the grant's `expires` and its
    /// zones' still ahead of `now`, its text the key. A zone's counts only while it ends before
    /// the grant's: none outlasts the grant. Nil once none is ahead, the grant's own included,
    /// or none can be read: a zone that ended stops nothing.
    static func expiry(
        _ expires: String?, _ zones: BoardView.Rows<BoardView.GrantZone>, now: Date
    ) -> (key: String, date: Date)? {
        func read(_ text: String?) -> (key: String, date: Date)? {
            text.flatMap { text in PairingPresenter.date(text).map { (key: text, date: $0) } }
        }
        let grant = read(expires)
        let zoneEnds = zones.rows.compactMap { read($0.expires) }.filter { zone in grant.map { zone.date < $0.date } ?? true }
        let ends = (grant.map { [$0] } ?? []) + zoneEnds
        return ends.filter { $0.date > now }.min { $0.date < $1.date }
    }

    /// A time to the whole second below, as the ledger keeps it: what it keeps reads back the same.
    static func wholeSeconds(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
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
        // The board's first read stands for its pairing: nothing that happened before it is
        // announced (CC-32).
        if record.since == nil { record.since = now }
        if let list = view.requests { readRequests(list) }
        if let list = view.inReview { readInReview(list) }
        if let list = view.events { readEvents(list) }
        let most = NotificationPresenter.atMostPerRead
        post += fresh.prefix(most)
        if fresh.count > most {
            post.append(NotificationPresenter.summary(board, count: fresh.count - most, launch: launching, now: now))
        }
        if let list = view.inProgress {
            readGrants(list)
            readEnds(list)
        }
    }

    /// Each of the board's events not seen before is announced, when the board wrote it after
    /// the app first read the board, within the catch-up window, and its kind is on; each is
    /// recorded as seen either way, and kept while it is within the window (CC-32).
    private mutating func readEvents(_ list: BoardView.Rows<BoardView.Event>) {
        let since = record.since ?? now
        let window = NotificationPresenter.catchUp
        var seen = record.events ?? [:]
        for row in list.rows {
            let key = NotificationPresenter.eventKey(row)
            guard seen[key] == nil, let at = PairingPresenter.date(row.t) else { continue }
            seen[key] = at
            // This Mac's own decision (CC-37): seen, and not announced back to it.
            let mine = NotificationPresenter.mineKey(kind: row.kind, taskId: row.taskId)
            if let sent = record.mine[mine], abs(at.timeIntervalSince(sent)) <= NotificationPresenter.echoWindow {
                record.mine[mine] = nil
                continue
            }
            guard at >= since, now.timeIntervalSince(at) <= window,
                settings.isOn(NotificationPresenter.kind(of: row.kind), for: board)
            else { continue }
            fresh.append(NotificationPresenter.event(board, row))
        }
        record.events = seen.filter { now.timeIntervalSince($0.value) <= window }
        record.mine = record.mine.filter { now.timeIntervalSince($0.value) <= window }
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

    /// Each listed task's grant: scheduled 15 minutes before the earliest of its expiries still
    /// ahead, posted at once when that is closer, never once every one has passed; moved when
    /// that end changes, taken back when the task holds no grant or leaves In Progress.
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
                guard let found = NotificationPresenter.expiry(expires, zones, now: now) else {
                    // Every expiry passed: it never notifies.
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
            if let held, PairingPresenter.date(held.expires) == end.date {
                // Decided already for this end. At a launch, one still to show is handed to the
                // center again, in place of the one it holds.
                if pending, !registered.contains(id) {
                    schedule.append(.init(notice(row, minutes: Int(lead / 60)), at: held.fires))
                }
                continue
            }
            // Another end: the first seen, a renewal, a zone that ends sooner or was renewed, or
            // the next once the one announced passed. One still to show moves, under the same
            // identifier.
            let left = end.date.timeIntervalSince(now)
            if left <= lead {
                if pending { cancel.append(id) }
                record.grants[row.id] = NotificationLedger.Grant(expires: end.key, fires: now)
                // To the nearest minute, and 1 at least: a grant set to end in 10 minutes reads 10.
                post.append(notice(row, minutes: max(1, Int((left / 60).rounded()))))
            } else {
                let fires = NotificationPresenter.wholeSeconds(end.date.addingTimeInterval(-lead))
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

    /// Each listed task's grant expired (CC-32), at the grant's own `expires`: scheduled while it
    /// is ahead, shown at once when it passed within the catch-up window and after the board's
    /// first read, never when it passed before; moved by a renewal, taken back when the task
    /// holds no grant or leaves In Progress. Off, an end is recorded all the same, and what was
    /// scheduled is taken back: turned on again, one still ahead is scheduled, and one that
    /// passed meanwhile shows nothing.
    private mutating func readEnds(_ list: BoardView.Rows<BoardView.InProgressTask>) {
        let on = settings.isOn(.expired, for: board)
        let since = record.since ?? now
        let named = Set(list.rows.map(\.id)).union(list.leftOutIds ?? [])
        for row in list.rows {
            let id = NotificationPresenter.expiredID(board, row.id)
            let held = record.ends[row.id]
            let end: (key: String, date: Date)
            switch row.grant {
            case .unread:
                // Not read yet: what was decided stands.
                continue
            case .noGrant:
                dropEnd(row.id, on: on)
                continue
            case .granted(let expires, _):
                guard let expires, let date = PairingPresenter.date(expires) else {
                    dropEnd(row.id, on: on)
                    continue
                }
                end = (expires, date)
            }
            let ahead = end.date > now
            if let held, PairingPresenter.date(held.expires) == end.date {
                // Decided already for this end. Off, one handed to the center is taken back. On,
                // one still ahead and not handed since the app started is handed again: at a
                // launch, or as the kind is turned on.
                if !on {
                    if ahead, registered.contains(id) { cancel.append(id) }
                } else if ahead, !registered.contains(id) {
                    schedule.append(.init(expiredNotice(row), at: held.fires))
                }
                continue
            }
            // Another end: the first seen, or a renewal.
            record.ends[row.id] = NotificationLedger.Grant(expires: end.key, fires: NotificationPresenter.wholeSeconds(end.date))
            guard on else {
                if let held, held.fires > now, registered.contains(id) { cancel.append(id) }
                continue
            }
            if ahead {
                // In place of the one scheduled under the task's identifier, if any.
                schedule.append(.init(expiredNotice(row), at: NotificationPresenter.wholeSeconds(end.date)))
            } else {
                if let held, held.fires > now { cancel.append(id) }
                if end.date >= since, now.timeIntervalSince(end.date) <= NotificationPresenter.catchUp {
                    post.append(expiredNotice(row))
                }
            }
        }
        // A task no longer listed: as for the grants about to end.
        for (task, held) in record.ends where !named.contains(task) {
            if list.namesEveryRow || now.timeIntervalSince(held.fires) > NotificationPresenter.keptWhileUnnamed {
                dropEnd(task, on: on)
            }
        }
    }

    private func expiredNotice(_ row: BoardView.InProgressTask) -> CCNotification {
        NotificationPresenter.expired(board, id: row.id, title: row.title)
    }

    /// Forgets a task's grant expired, and takes back its notification if it is still to show
    /// and was handed to the center: while the kind is on, or since the app started.
    private mutating func dropEnd(_ task: String, on: Bool) {
        guard let held = record.ends.removeValue(forKey: task) else { return }
        let id = NotificationPresenter.expiredID(board, task)
        if held.fires > now, on || registered.contains(id) { cancel.append(id) }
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
