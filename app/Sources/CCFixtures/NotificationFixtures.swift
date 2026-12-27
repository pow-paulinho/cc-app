import CCStudioModel
import Foundation

/// The Notifications window's states (CC-7), with the fixture data a reviewer needs to see
/// each: every kind on, kinds off, notifications off for CC in System Settings, no board
/// paired, what happened off on one board while what needs the person is on (CC-32), and the
/// Questions of the sessions the person started off on one board and on on the other (CC-67).
/// Foundation only: the catalog draws them, and the link test walks them on Linux.
public enum NotificationFixtures {
    /// One state: its name, and the window's content in it.
    public struct State: Sendable {
        public let name: String
        public let screen: NotificationsScreen
    }

    public static let commitcycle = StudioFixtures.commitcycle
    public static let ccApp = StudioFixtures.ccApp
    public static let long = StudioFixtures.long

    public static let all: [State] = [
        State(
            name: "kinds-on",
            screen: NotificationsPresenter.screen(
                boards: [commitcycle, ccApp], settings: NotificationSettings(), authorization: .allowed)),
        State(
            name: "kinds-off",
            screen: NotificationsPresenter.screen(
                boards: [commitcycle, ccApp, long],
                settings: NotificationSettings(off: [
                    commitcycle: [.handIns, .paused, .expired], ccApp: [.requests, .grants, .decided, .canceled],
                    long: Set(NotificationKind.allCases),
                ]),
                authorization: .allowed)),
        State(
            name: "permission-denied",
            screen: NotificationsPresenter.screen(
                boards: [commitcycle, ccApp], settings: NotificationSettings(off: [ccApp: [.grants]]), authorization: .denied)),
        State(
            name: "no-board-paired",
            screen: NotificationsPresenter.screen(boards: [], settings: NotificationSettings(), authorization: .notDetermined)),
        State(
            name: "what-happened-off",
            screen: NotificationsPresenter.screen(
                boards: [ccApp], settings: NotificationSettings(off: [ccApp: [.decided, .closed, .sentBack, .paused, .canceled, .expired]]),
                authorization: .allowed)),
        // CC-67
        State(
            name: "questions-off",
            screen: NotificationsPresenter.screen(
                boards: [commitcycle, ccApp], settings: NotificationSettings(off: [commitcycle: [.questions]]), authorization: .allowed)),
    ]

    /// The state of this name.
    public static func state(named name: String) -> State? {
        all.first { $0.name == name }
    }
}

/// A notification center that records what it is handed and shows nothing: the tests'. It
/// says what System Settings allows as the test sets it, and asking turns a center macOS has
/// not asked yet to `answer`.
public final class RecordingNotificationCenter: CCNotificationCenter, @unchecked Sendable {
    /// A scheduled notification, as handed over.
    public struct Scheduled: Equatable, Sendable {
        public let notification: CCNotification
        public let at: Date
    }

    private let lock = NSLock()
    private var _posted: [CCNotification] = []
    private var _scheduled: [Scheduled] = []
    private var _cancelled: [String] = []
    private var _pending: [String: Scheduled] = [:]
    private var _removed: [BoardName] = []
    private var _asks = 0
    private var _authorization: NotificationAuthorization
    private let answer: NotificationAuthorization

    /// A center with `authorization`, which asking turns to `answer` while it is not determined.
    public init(authorization: NotificationAuthorization = .allowed, answer: NotificationAuthorization = .allowed) {
        _authorization = authorization
        self.answer = answer
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// Every notification posted, in order.
    public var posted: [CCNotification] { locked { _posted } }
    /// Every notification handed over to schedule, in order.
    public var scheduled: [Scheduled] { locked { _scheduled } }
    /// Every identifier taken back, in order.
    public var cancelled: [String] { locked { _cancelled } }
    /// What is scheduled and not taken back, by identifier: the newest of each.
    public var pending: [String: Scheduled] { locked { _pending } }
    /// Every board whose notifications were all taken back, shown ones included, in order.
    public var removed: [BoardName] { locked { _removed } }
    /// How many times the person was asked.
    public var asks: Int { locked { _asks } }

    /// What System Settings allows from now on: a person turned notifications off, say.
    public func set(_ authorization: NotificationAuthorization) {
        locked { _authorization = authorization }
    }

    /// Forgets what it recorded, keeping what is pending, as a center does across a restart.
    public func clearRecord() {
        locked {
            _posted = []
            _scheduled = []
            _cancelled = []
            _removed = []
        }
    }

    public func post(_ notification: CCNotification) {
        locked { _posted.append(notification) }
    }

    public func schedule(_ notification: CCNotification, at date: Date) {
        locked {
            let scheduled = Scheduled(notification: notification, at: date)
            _scheduled.append(scheduled)
            _pending[notification.id] = scheduled
        }
    }

    public func cancel(_ identifiers: [String]) {
        locked {
            _cancelled += identifiers
            for id in identifiers { _pending[id] = nil }
        }
    }

    public func removeAll(of board: BoardName) async {
        locked {
            _removed.append(board)
            _pending = _pending.filter { $0.value.notification.board != board }
        }
    }

    public func requestAuthorization() async -> Bool {
        locked {
            _asks += 1
            if _authorization == .notDetermined { _authorization = answer }
            return _authorization == .allowed
        }
    }

    public func authorization() async -> NotificationAuthorization {
        locked { _authorization }
    }
}
