import Foundation

/// The Notifications window at one moment: per paired board, a switch for each kind, in two
/// groups (CC-32), and,
/// while System Settings has notifications off for CC, one line that says so with a button
/// that opens System Settings at Notifications. ``NotificationsPresenter`` makes it; the view
/// lays it out and decides nothing.
public struct NotificationsScreen: Equatable, Sendable {
    public let title: String
    public let lede: String
    /// While notifications are off for CC in System Settings: the line that says so.
    public let denied: NotificationsDenied?
    /// Each paired board, in order.
    public let boards: [NotificationsBoard]
    /// What the window says while no board is paired.
    public let empty: String?
}

/// The line that says notifications are off for CC in System Settings, and its button.
public struct NotificationsDenied: Equatable, Sendable {
    public let text: String
    /// 'Open System Settings': it opens the system's Notifications settings, a pane of the
    /// Mac's own, never the console. It is not a ``Place``, and carries no address: the app
    /// alone knows how to open the pane.
    public let button: String
    public let action: NotificationsAction
}

/// One board's switches, in two groups: what needs the person, and what happened (CC-32).
public struct NotificationsBoard: Equatable, Sendable, Identifiable {
    public let board: BoardName
    /// `tenant/repo`.
    public let title: String
    /// What needs the person: requests, hand-ins, grants about to end and questions (CC-67);
    /// then what happened: decisions, tasks closed, sent back, paused and canceled, and grants
    /// expired.
    public let groups: [NotificationsGroup]

    public var id: BoardName { board }

    /// Every switch, in the groups' order.
    public var switches: [NotificationSwitch] { groups.flatMap(\.switches) }
}

/// A group of a board's switches, under a heading of its own (CC-32).
public struct NotificationsGroup: Equatable, Sendable, Identifiable {
    /// 'What needs you', 'What happened'.
    public let title: String
    public let switches: [NotificationSwitch]

    public var id: String { title }
}

/// A kind of notification on a board, on or off.
public struct NotificationSwitch: Equatable, Sendable, Identifiable {
    public let kind: NotificationKind
    public let label: String
    /// What turns it on: 'A task moves to In Review'.
    public let detail: String
    public let isOn: Bool
    /// What VoiceOver calls the switch: 'Hand-ins on pow/cc-app'.
    public let voiceOver: String
    /// What flipping it does: the other state.
    public let action: NotificationsAction

    public var id: NotificationKind { kind }
}

/// What a control of the Notifications window does: turn a kind on or off for a board, or
/// open the system's Notifications settings. Nothing here reaches the board.
public enum NotificationsAction: Hashable, Sendable {
    case set(NotificationKind, on: Bool, BoardName)
    case openSystemSettings
}

/// The Notifications window's words, from the boards paired, the settings and what System
/// Settings allows.
public enum NotificationsPresenter {
    /// The window's title, and the menu's and This Mac's button that opens it.
    public static let title = "Notifications"
    /// The menu's row and This Mac's button.
    public static let open = "Notifications…"
    /// The line while notifications are off for CC, in the window and in the menu.
    public static let deniedText = "Notifications are off for CC in System Settings"
    /// Its button.
    public static let openSettings = "Open System Settings"

    public static func screen(
        boards: [BoardName], settings: NotificationSettings, authorization: NotificationAuthorization
    ) -> NotificationsScreen {
        NotificationsScreen(
            title: title,
            lede: "What CC tells you about, board by board. A click on a notification opens its page in CC.",
            denied: authorization == .denied
                ? NotificationsDenied(text: deniedText, button: openSettings, action: .openSystemSettings) : nil,
            boards: boards.sorted().map { board in
                NotificationsBoard(
                    board: board, title: board.description,
                    groups: groups.map { title, kinds in
                        NotificationsGroup(
                            title: title, switches: kinds.map { toggle($0, on: settings.isOn($0, for: board), board: board) })
                    })
            },
            empty: boards.isEmpty ? "No board is paired yet. Pair a board, and choose here what CC tells you about it." : nil)
    }

    /// The groups of switches, each kind in one (CC-32): what needs the person, CC-7's and the
    /// questions of the sessions they started (CC-67), and what happened on the board.
    static let groups: [(title: String, kinds: [NotificationKind])] = [
        ("What needs you", [.requests, .handIns, .grants, .questions]),
        ("What happened", [.decided, .closed, .sentBack, .paused, .canceled, .expired]),
    ]

    static func toggle(_ kind: NotificationKind, on: Bool, board: BoardName) -> NotificationSwitch {
        NotificationSwitch(
            kind: kind, label: label(kind), detail: detail(kind), isOn: on, voiceOver: "\(label(kind)) on \(board)",
            action: .set(kind, on: !on, board))
    }

    /// A kind's name: 'Access requests', 'Hand-ins', 'Grants about to end'.
    public static func label(_ kind: NotificationKind) -> String {
        switch kind {
        case .requests: "Access requests"
        case .handIns: "Hand-ins"
        case .grants: "Grants about to end"
        case .questions: "Questions"
        case .decided: "Access decisions"
        case .closed: "Tasks closed"
        case .sentBack: "Tasks sent back"
        case .paused: "Tasks paused"
        case .canceled: "Tasks canceled"
        case .expired: "Grants expired"
        }
    }

    /// What turns a kind on.
    public static func detail(_ kind: NotificationKind) -> String {
        switch kind {
        case .requests: "A task asks for access to a zone"
        case .handIns: "A task moves to In Review"
        case .grants: "15 minutes before a task's grant ends"
        case .questions: "A session you started waits for you in its terminal"
        case .decided: "An access request is approved or denied"
        case .closed: "A task in review is closed"
        case .sentBack: "A task in review is sent back"
        case .paused: "A task in progress is paused"
        case .canceled: "A task is canceled"
        case .expired: "A task's grant ends while it is in progress"
        }
    }
}

/// The Notifications window's model: the app's, around its notifier, or a fixture of the
/// catalog. The view draws its screen, and hands it each switch flipped and each button pressed.
@MainActor
public protocol NotificationsViewModel: AnyObject {
    /// The screen to draw now.
    var screen: NotificationsScreen { get }
    /// Does what a switch or the button does.
    func perform(_ action: NotificationsAction)
    /// Called after every change of the screen: the view's, to draw it again.
    var onChange: (@MainActor () -> Void)? { get set }
}

/// The app's Notifications window: the notifier's screen, its switches set through the
/// notifier, and Open System Settings handed to the app, which alone opens the pane.
@MainActor
public final class NotificationsWindowModel: NotificationsViewModel {
    public var onChange: (@MainActor () -> Void)?
    private let notifier: Notifier
    private let openSystemSettings: @MainActor () -> Void

    public init(notifier: Notifier, openSystemSettings: @escaping @MainActor () -> Void) {
        self.notifier = notifier
        self.openSystemSettings = openSystemSettings
        notifier.observe { [weak self] in self?.onChange?() }
    }

    public var screen: NotificationsScreen { notifier.screen }

    public func perform(_ action: NotificationsAction) {
        switch action {
        case .set(let kind, let on, let board): notifier.set(kind, on: on, for: board)
        case .openSystemSettings: openSystemSettings()
        }
    }
}
