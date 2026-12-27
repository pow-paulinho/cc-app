import CCBoardView
import CCSessions
import Foundation

/// The sessions ⌘K finds (CC-69): this Mac's, as the core reported them last, and each named
/// SSH host's, as the core read it last, with the title of each task they work on as its
/// board's view names it. The app matches them itself, from the Studio's state, for the query
/// the core's answer is for: ⌘K asks the core nothing for them, and there is no new read.
public struct FindSessions: Equatable, Sendable {
    /// A named host whose last read answered, and its sessions as the core listed them: the
    /// newest first.
    public struct Host: Equatable, Sendable {
        /// As the person named it in Machines.
        public var host: String
        public var sessions: [HostsView.Session]

        public init(host: String, sessions: [HostsView.Session]) {
            self.host = host
            self.sessions = sessions
        }
    }

    /// This Mac's sessions, as the core listed them: the newest state first.
    public var mac: [SessionsView.Session]
    /// The hosts read, in the order the person named them in Machines.
    public var hosts: [Host]
    /// Each task's title, by board, as the board's view names it: a task its lists do not hold
    /// has none here.
    public var titles: [BoardName: [String: String]]

    public init(mac: [SessionsView.Session] = [], hosts: [Host] = [], titles: [BoardName: [String: String]] = [:]) {
        self.mac = mac
        self.hosts = hosts
        self.titles = titles
    }

    /// What the Studio's state holds of the sessions, as the sessions page shows them: none
    /// while the core is not running; this Mac's once the core reported them; and a host's
    /// once its last read answered, as Machines' parts show them.
    public init(_ state: StudioState) {
        guard state.core.isRunning else {
            self.init()
            return
        }
        let mac = state.sessions?.sessions.rows ?? []
        let hosts = state.machines.hosts.compactMap { name -> Host? in
            guard let read = state.machines.read(name), read.status == .read, let sessions = read.sessions else { return nil }
            return Host(host: name, sessions: sessions.rows)
        }
        let tasks = mac.map { ($0.board, $0.task) } + hosts.flatMap { $0.sessions.map { ($0.board, $0.task) } }
        var titles: [BoardName: [String: String]] = [:]
        for (name, task) in tasks {
            guard let task, let board = name.flatMap(BoardName.init), titles[board]?[task] == nil,
                let title = SessionPlacePresenter.title(task, view: state.views[board]?.view, read: nil)
            else { continue }
            titles[board, default: [:]][task] = title
        }
        self.init(mac: mac, hosts: hosts, titles: titles)
    }

    /// Whether no session is known: ⌘K's rows are then the core's alone.
    public var isEmpty: Bool {
        mac.isEmpty && hosts.allSatisfy { $0.sessions.isEmpty }
    }

    /// The title the board's view gives a task, if it holds the task.
    func title(_ task: String?, on board: BoardName) -> String? {
        task.flatMap { titles[board]?[$0] }
    }
}
