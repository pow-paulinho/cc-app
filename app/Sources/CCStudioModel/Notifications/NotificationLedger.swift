import Foundation

/// What the app keeps to notify each item once, across restarts: per board, the pending
/// access requests and the tasks In Review it has seen, and the grant expiry it notified or
/// scheduled for each task In Progress; and, since CC-32, when it first read the board, the
/// board's events it has seen, and the end of each grant it announced or scheduled as
/// expired; and, since CC-67, the waits of the sessions on the board it has seen. Ids and times
/// only: no title, no reason, no key. The
/// app keeps it in one file in its Application Support (``NotificationLedgerFile``); the core
/// writes nothing.
public struct NotificationLedger: Codable, Equatable, Sendable {
    /// What one board's notifications have seen.
    public struct Board: Codable, Equatable, Sendable {
        /// Each pending access request seen, by its id, with when it was first seen. Nil until
        /// the board's requests were first read: that read records them all, and notifies none.
        public var requests: [String: Date]?
        /// Each task seen In Review, by its id, with when it was first seen there this time:
        /// the hand-in's key. A task that leaves In Review is forgotten, so its next hand-in
        /// is another. Nil until the board's tasks were first read: that read records them
        /// all, and notifies none.
        public var inReview: [String: Date]?
        /// The grant notified or scheduled for each task In Progress, by its id.
        public var grants: [String: Grant]
        /// When the app first read the board, which stands for its pairing: no event of the
        /// board's before it is announced (CC-32). Nil in a ledger an earlier app kept, until the
        /// board's next read.
        public var since: Date?
        /// Each of the board's events seen, by its key (``NotificationPresenter/eventKey(_:)``),
        /// with the time the board wrote on it (CC-32). Kept while that time is within the
        /// catch-up window: an older event is never announced. Nil until the board's events were
        /// first read.
        public var events: [String: Date]?
        /// The end announced or scheduled as expired for the grant of each task In Progress, by
        /// its id (CC-32): when it shows, or showed, is that end.
        public var ends: [String: Grant]
        /// The decisions this Mac sent, by their kind and task (``SentWrite/key``), with when
        /// (CC-37): the board's event for one is this Mac's own, recorded as seen and not
        /// announced. Kept while within the catch-up window, or until its event comes.
        public var mine: [String: Date]
        /// Each session on the board that waited for the person, by its id, with the `since` of
        /// that wait as the core gave it (CC-67): its question was notified, or recorded as seen
        /// while the kind was off. Forgotten once the session is seen doing anything but waiting,
        /// so that its next wait notifies; one the core no longer lists is kept for 30 days from
        /// its `since`. Nil until a question was first seen on the board.
        public var questions: [String: String]?

        public init(
            requests: [String: Date]? = nil, inReview: [String: Date]? = nil, grants: [String: Grant] = [:],
            since: Date? = nil, events: [String: Date]? = nil, ends: [String: Grant] = [:], mine: [String: Date] = [:],
            questions: [String: String]? = nil
        ) {
            self.requests = requests
            self.inReview = inReview
            self.grants = grants
            self.since = since
            self.events = events
            self.ends = ends
            self.mine = mine
            self.questions = questions
        }

        /// A board as kept, by this app or an earlier one, which kept no `since`, `events`,
        /// `ends`, `mine` or `questions`.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            requests = try container.decodeIfPresent([String: Date].self, forKey: .requests)
            inReview = try container.decodeIfPresent([String: Date].self, forKey: .inReview)
            grants = try container.decodeIfPresent([String: Grant].self, forKey: .grants) ?? [:]
            since = try container.decodeIfPresent(Date.self, forKey: .since)
            events = try container.decodeIfPresent([String: Date].self, forKey: .events)
            ends = try container.decodeIfPresent([String: Grant].self, forKey: .ends) ?? [:]
            mine = try container.decodeIfPresent([String: Date].self, forKey: .mine) ?? [:]
            questions = try container.decodeIfPresent([String: String].self, forKey: .questions)
        }

        enum CodingKeys: String, CodingKey {
            case requests, grants, since, events, ends, mine, questions
            case inReview = "in_review"
        }
    }

    /// A grant's notification: the end it announces, its key, and when it shows, or showed.
    public struct Grant: Codable, Equatable, Sendable {
        /// The end it announces, as the view gave it: the earliest of the grant's and its
        /// zones' expiries that was still ahead when it was decided.
        public var expires: String
        /// When its notification shows: 15 minutes before that end, or at once when it was
        /// first seen closer than that.
        public var fires: Date

        public init(expires: String, fires: Date) {
            self.expires = expires
            self.fires = fires
        }
    }

    /// The shape of the file, which a newer app may change.
    public var version: Int
    /// Each board's, by `tenant/repo`. A board with none has never been read with
    /// notifications on this Mac, or was unpaired since.
    public var boards: [String: Board]

    public init(boards: [String: Board] = [:]) {
        version = Self.currentVersion
        self.boards = boards
    }

    public static let currentVersion = 1
}

/// Where the ledger is kept: a file in the app, memory in the tests and the catalog.
@MainActor
public protocol NotificationLedgerStore: AnyObject {
    /// The ledger kept, or nil when none is, or what is kept cannot be read.
    func load() -> NotificationLedger?
    /// Keeps the ledger, in place of the one kept.
    func save(_ ledger: NotificationLedger) throws
}

/// The ledger in memory only: the catalog's, and the tests'.
@MainActor
public final class NotificationLedgerMemory: NotificationLedgerStore {
    public private(set) var ledger: NotificationLedger?
    /// How many times it was saved.
    public private(set) var saves = 0

    public init(_ ledger: NotificationLedger? = nil) {
        self.ledger = ledger
    }

    public func load() -> NotificationLedger? { ledger }

    public func save(_ ledger: NotificationLedger) throws {
        self.ledger = ledger
        saves += 1
    }
}

/// The ledger in one JSON file, written whole, atomically, each time it changes: the app's
/// is `notifications.json` in its Application Support folder. A file that cannot be read, or
/// is of a newer shape, reads as none: every board's next read is then its first, which
/// records what it finds and notifies nothing.
@MainActor
public final class NotificationLedgerFile: NotificationLedgerStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// The app's file: `<Application Support>/<bundle identifier>/notifications.json`.
    public static func application(bundleIdentifier: String) -> NotificationLedgerFile? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let folder = support.appendingPathComponent(bundleIdentifier, isDirectory: true)
        return NotificationLedgerFile(url: folder.appendingPathComponent("notifications.json"))
    }

    public func load() -> NotificationLedger? {
        guard let data = try? Data(contentsOf: url),
            let ledger = try? Self.decoder.decode(NotificationLedger.self, from: data),
            ledger.version == NotificationLedger.currentVersion
        else { return nil }
        return ledger
    }

    public func save(_ ledger: NotificationLedger) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(ledger).write(to: url, options: .atomic)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
