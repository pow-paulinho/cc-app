import CCBoardView
import Foundation

// Where CC-38's forms and writes open from: New task in the room and in CC's menu; File a
// task on an active plan's unfiled item, and File the difference on a stale one; on a task's
// page, Scope it and Move to Todo in Triage, Edit the spec and Ask for access in Todo, and
// Ask for access In Progress. CC-74: and Amend the ask In Progress and In Review, where the
// console offers it, in the place of Edit the spec. Each opens a form, or the confirmation
// sheet itself: none sends anything. They show while the core runs and the board takes the
// key, as Approve and Deny do.

/// A button that does one of the Studio's actions inside the app (CC-38): New task…, Scope it…
public struct ActionButton: Equatable, Sendable, Identifiable {
    public let text: String
    public let voiceOver: String
    public let action: StudioAction
    /// The page's first thing to do: drawn as its primary button.
    public let isPrimary: Bool

    public init(text: String, voiceOver: String, action: StudioAction, isPrimary: Bool = false) {
        self.text = text
        self.voiceOver = voiceOver
        self.action = action
        self.isPrimary = isPrimary
    }

    public var id: String { text }
}

extension StudioPresenter {
    /// New task…: the form, in the app, which files a task in Triage through the confirmation
    /// sheet (CC-38).
    public static func newTask(_ board: BoardName) -> ActionButton {
        ActionButton(
            text: "New task…", voiceOver: "New task on \(board). Files it in Triage, after Touch ID or your Mac's password",
            action: .compose(.newTask(board)))
    }
}

extension MenuPresenter {
    /// A board's New task… row in CC's menu: the Studio comes forward with the form. Nil while
    /// nothing could send it: the core is not running, or the board does not take the key.
    static func newTask(_ board: BoardName, state: StudioState) -> MenuRow? {
        guard state.core.isRunning, state.views[board]?.isNotPaired != true, !state.isUnheld(board) else { return nil }
        return MenuRow(text: "New task…", voiceOver: "New task on \(board)", action: .compose(.newTask(board)))
    }
}

extension PagePresenter {
    /// The page with what can be written from it (CC-38): a task's page's buttons, and a plan's
    /// items' File a task… Nothing while the core is not running, or the board does not take
    /// the key or nothing reads it, or the page holds nothing read.
    static func withTaskWrites(_ screen: PageScreen, read: PageView.Snapshot?, around: Around) -> PageScreen {
        var screen = screen
        guard let board = screen.place.board, around.core.isRunning, !around.isNotPaired, !around.isUnheld,
            let read, read.state != .notPaired, read.state != .notFound
        else { return screen }
        if let task = read.task {
            screen.actions = taskActions(task, board: board)
        }
        if let plan = read.plan, plan.state == .active {
            screen = withFiling(screen, plan: plan, board: board)
        }
        return screen
    }

    /// A task's buttons, by its state: what the console offers before the gate, asking for a
    /// zone from Todo on, and amending the ask after the gate (CC-74). Whether the gate would
    /// take any of it is the board's to say.
    static func taskActions(_ task: PageView.TaskPage, board: BoardName) -> [ActionButton] {
        let scope = ActionButton(
            text: task.state == "Triage" ? "Scope it…" : "Edit the spec…",
            voiceOver: "\(task.state == "Triage" ? "Scope" : "Edit the spec of") \(task.id): the four answers before the gate",
            action: .compose(.scope(board, task: task.id)), isPrimary: true)
        let ask = ActionButton(
            text: "Ask for access…", voiceOver: "Ask for access to a zone for \(task.id)",
            action: .compose(.askForAccess(board, task: task.id)))
        // CC-74: the console's Amend the ask (TaskDetail.vue, canAmend), as the person signed in.
        let amend = ActionButton(
            text: "Amend the ask…", voiceOver: "Amend the ask of \(task.id): its goal, non-goals and criteria, as the person signed in",
            action: .compose(.amend(board, task: task.id)))
        switch task.state {
        case "Triage":
            let todo = ActionButton(
                text: "Move to Todo", voiceOver: "Move \(task.id) to Todo, after Touch ID or your Mac's password",
                action: .decide(ProposedWrite(board: board, task: .todo(task: task.id, title: task.title))))
            return task.scope == nil ? [todo] : [scope, todo]
        case "Todo":
            return task.scope == nil ? [ask] : [scope, ask]
        case "In Progress":
            return [amend, ask]
        case "In Review":
            return [amend]
        default:
            return []
        }
    }

    /// A plan's page with File a task… on each unfiled item, and File the difference… on each
    /// stale one, as the console offers them on an active plan.
    static func withFiling(_ screen: PageScreen, plan: PageView.Plan, board: BoardName) -> PageScreen {
        var items: [String: (PageView.Item, String)] = [:]
        for phase in plan.phases.rows {
            for item in phase.items.rows where item.state == .unfiled || item.state == .stale {
                items["\(phase.key)-\(item.key)"] = (item, phase.key)
            }
        }
        guard !items.isEmpty else { return screen }
        let sections = screen.sections.map { section in
            PageSection(
                id: section.id, title: section.title, count: section.count, chip: section.chip,
                blocks: section.blocks.map { block in
                    guard case .rows(let rows) = block else { return block }
                    return .rows(
                        rows.map { row in
                            guard let (item, _) = items[row.id] else { return row }
                            var row = row
                            let stale = item.state == .stale
                            let ref = "\(plan.id)#\(item.key)"
                            row.actions = [
                                ActionButton(
                                    text: stale ? "File the difference…" : "File a task…",
                                    voiceOver: stale ? "File the difference of \(ref) as a task" : "File a task on \(ref)",
                                    action: .compose(.fileTask(board, plan: plan.id, item: item.key, text: item.text, stale: stale)))
                            ]
                            return row
                        })
                })
        }
        return PageScreen(
            place: screen.place, back: screen.back, eyebrow: screen.eyebrow, title: screen.title, voiceOver: screen.voiceOver,
            lastRead: screen.lastRead, chips: screen.chips, notice: screen.notice, loading: screen.loading, empty: screen.empty,
            sections: sections, copies: screen.copies, board: screen.board, actions: screen.actions)
    }
}
