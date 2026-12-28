import CCBoardView
import CCStudioModel
import Foundation

// The pages of CC-33 with fixture data: the audit trail, the files changed most recently,
// a folder's history, and a Done task's whole history with its audit record, each read,
// read with long content and empty. No text holds an address: the link test fails on one.

extension PageFixtures {
    /// The folder whose history the file page is drawn of.
    public static let folder = "apps/dashboard/src/views/"

    /// The Done task whose whole history the task-history page is drawn of.
    public static let doneTask = "CC-9"

    static func historyPlace(_ kind: Kind, notFound: Bool) -> Place {
        switch kind {
        case .audit: .audit(lists)
        case .files: .files(lists)
        case .file: .file(lists, folder)
        default: .task(board, notFound ? "CC-404" : doneTask)
        }
    }

    /// What the core read of a page of CC-33, as `facts` asks.
    static func history(_ page: inout PageView.Snapshot, kind: Kind, facts: Facts) {
        switch kind {
        case .audit: page.audit = facts == .content ? audit() : facts == .long ? longAudit() : emptyAudit()
        case .files: page.recentFiles = facts == .content ? recentFiles() : facts == .long ? longRecentFiles() : .init(rows: .init(rows: []))
        case .file:
            page.file = facts == .content ? fileHistory() : facts == .long ? longFileHistory() : PageView.FileHistory(path: folder, folder: true, tasks: .init(rows: []))
        default: page.task = facts == .content ? doneTaskPage() : facts == .long ? longDoneTaskPage() : emptyDoneTaskPage()
        }
    }

    // MARK: - The states beyond the eight

    /// The states a page of CC-33 is drawn in besides, after the eight (as a plan's are,
    /// CC-30): the audit trail filtered on its second page, and matching nothing; a path the
    /// core would not send; and a Done task while both of its reads are under way.
    public static func historyStateNames(_ kind: Kind) -> [String] {
        switch kind {
        case .audit: ["filtered", "no-match"]
        case .file: ["path-not-sent"]
        case .taskHistory: ["reading"]
        default: []
        }
    }

    /// The search, filters and page the audit trail's filtered state shows: blocks, notable
    /// only, the most recent first, the second page.
    public static let filteredQuery = AuditQuery(
        search: "drawer", kind: .block, notableOnly: true, sort: .recent, cursor: "WzEsMzQsIjIwMjYtMTItMjAiLCJDQy0xNDAwIl0", earlier: [nil])

    /// A state of ``historyStateNames(_:)``; nil for any other.
    static func historyState(_ kind: Kind, _ name: String) -> StudioState? {
        switch (kind, name) {
        case (.audit, "filtered"):
            return opened(.audit(lists, filteredQuery)) { page in
                page.audit = PageView.AuditPage(
                    totals: audit().totals, count: 27,
                    rows: .init(rows: [
                        .init(id: "CC-1386", title: "Show the drawer's grant as it ends", total: 12, notable: 2, lastAt: iso(-8 * 86_400)),
                        .init(id: "CC-1371", title: "Keep the drawer open across a board read", total: 6, notable: 1, lastAt: iso(-11 * 86_400)),
                    ]))
            }
        case (.audit, "no-match"):
            return opened(.audit(lists, AuditQuery(search: "nothing like this", kind: .accessDenied))) { page in
                page.audit = PageView.AuditPage(totals: audit().totals, count: 0, rows: .init(rows: []))
            }
        case (.file, "path-not-sent"):
            // What the window shows of a page the core would not open: not found, in no
            // words of the board's.
            var state = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: lists)
            let place = Place.file(lists, "apps/dashboard/src/views/Board.vue")
            state.open(place)
            if let address = place.page {
                state.receive(PageView.Snapshot(page: "", board: address.board, place: address.place, state: .notFound))
            }
            return state
        case (.taskHistory, "reading"):
            return opened(.task(board, doneTask)) { $0.task = readingDoneTaskPage() }
        default:
            return nil
        }
    }

    /// A Done task's audit record and history, which lie below the fold of its page, drawn
    /// alone: shown with their buttons, being read, and read with as much as the page holds.
    public static let taskPartsStateNames = ["earlier", "reading", "full"]

    /// A state of ``taskPartsStateNames``: the task-history page's content, reading or long.
    public static func taskPartsState(_ name: String) -> StudioState {
        switch name {
        case "reading": state(.taskHistory, "reading")
        case "full": state(.taskHistory, "long")
        default: state(.taskHistory, "content")
        }
    }

    /// A place opened over its board's room, and read nine seconds before the fixtures' clock.
    static func opened(_ place: Place, read: (inout PageView.Snapshot) -> Void) -> StudioState {
        var state = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: place.board ?? board)
        state.open(place)
        guard let address = place.page else { return state }
        var page = PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: iso(-9))
        read(&page)
        state.receive(page)
        return state
    }

    // MARK: - The audit trail

    /// Six tasks with history, the most notable first: one page, the board's every total.
    public static func audit() -> PageView.AuditPage {
        PageView.AuditPage(
            totals: .init(block: 12, reverted: 2, accessRequested: 7, accessApproved: 5, accessDenied: 1, close: 41),
            count: 6,
            rows: .init(rows: [
                .init(id: "CC-1431", title: "Show a zone's risk in the task drawer", total: 34, notable: 6, lastAt: iso(-30 * 60)),
                .init(id: "CC-1428", title: "Answer access requests from the review page", total: 21, notable: 3, lastAt: iso(-12 * 60)),
                .init(id: "CC-1419", title: "Keep the board's filters in the address", total: 18, notable: 1, lastAt: iso(-5 * 3600)),
                .init(id: "CC-1402", title: "Name the zone in the hook's refusal", total: 9, notable: 1, lastAt: iso(-26 * 3600)),
                .init(id: "CC-1390", title: "Export a task's history as Markdown", total: 7, notable: 0, lastAt: iso(-3 * 86_400)),
                .init(id: "CC-1388", title: "Count the board's requests by hour", total: 1, notable: 0, lastAt: iso(-6 * 86_400)),
            ]))
    }

    /// A full first page of 25 tasks whose titles run long, of more than the board counts.
    static func longAudit() -> PageView.AuditPage {
        let rows: [PageView.AuditRow] = (0..<25).map(longAuditRow)
        return PageView.AuditPage(
            totals: .init(block: 18_204, reverted: 1_311, accessRequested: 9_877, accessApproved: 7_402, accessDenied: 2_315, close: 12_090),
            count: 10_000, rows: .init(rows: rows), next: "WzEsMzQsIjIwMjYtMTItMjAiLCJDQy0xMjAwIl0")
    }

    static func longAuditRow(_ index: Int) -> PageView.AuditRow {
        let title: String =
            "Task \(index) with a title long enough to wrap at the smallest window: the drawer, the board, the zones and the plans, each with its states"
        let seconds: Double = Double(-index * 3_600 - 60)
        return PageView.AuditRow(id: "CC-\(1_400 - index)", title: title, total: 500 - index, notable: index % 3 == 0 ? 0 : 40 - index, lastAt: iso(seconds))
    }

    /// Nothing recorded yet: every total nought.
    static func emptyAudit() -> PageView.AuditPage {
        PageView.AuditPage(totals: .init(), count: 0, rows: .init(rows: []))
    }

    // MARK: - The files' history

    /// Five files changed most recently, newest first: one page.
    public static func recentFiles() -> PageView.RecentFiles {
        PageView.RecentFiles(
            rows: .init(rows: [
                .init(
                    path: "apps/dashboard/src/views/Board.vue", taskId: "CC-1431", title: "Show a zone's risk in the task drawer", state: "In Review",
                    recordedAt: iso(-30 * 60), tasks: 14),
                .init(
                    path: "apps/dashboard/src/components/task/TaskDrawer.vue", taskId: "CC-1431", title: "Show a zone's risk in the task drawer",
                    state: "In Review", recordedAt: iso(-30 * 60), tasks: 9),
                .init(
                    path: "apps/api/src/routes/requests.ts", taskId: "CC-1428", title: "Answer access requests from the review page",
                    state: "In Progress", recordedAt: iso(-2 * 3600), tasks: 6),
                .init(
                    path: "apps/dashboard/src/lib/route.ts", taskId: "CC-1419", title: "Keep the board's filters in the address", state: "Done",
                    recordedAt: iso(-5 * 3600), tasks: 3),
                .init(
                    path: "packages/hook/src/refuse.ts", taskId: "CC-1402", title: "Name the zone in the hook's refusal", state: "Done",
                    recordedAt: iso(-26 * 3600), tasks: 1),
            ]))
    }

    /// A full page of 50 files deep in the tree, with a next page.
    static func longRecentFiles() -> PageView.RecentFiles {
        let rows: [PageView.RecentFile] = (0..<50).map(longRecentFile)
        return PageView.RecentFiles(rows: .init(rows: rows), next: "WyIyMDI2LTEyLTIwIiwiQ0MtMTIwMCIsImEvYi5zd2lmdCJd")
    }

    static func longRecentFile(_ index: Int) -> PageView.RecentFile {
        let path: String = "apps/dashboard/src/components/task/drawer/sections/deep/in/the/tree/DrawerSectionNumber\(index).vue"
        let title: String = "A task whose title runs long enough to wrap at the smallest window, number \(index)"
        let seconds: Double = Double(-index * 1_800 - 60)
        return PageView.RecentFile(path: path, taskId: "CC-\(1_400 - index)", title: title, state: "Done", recordedAt: iso(seconds), tasks: index + 1)
    }

    /// The folder's history: three tasks, one whose files the agent reported, one the board
    /// no longer has.
    public static func fileHistory() -> PageView.FileHistory {
        PageView.FileHistory(
            path: folder, folder: true,
            tasks: .init(rows: [
                .init(
                    taskId: "CC-1431", title: "Show a zone's risk in the task drawer", state: "In Review",
                    goal: "The drawer shows the risk of each zone the task declared, as the zone map writes it.", status: "modified",
                    source: .git, recordedAt: iso(-30 * 60), files: .init(rows: ["apps/dashboard/src/views/Board.vue", "apps/dashboard/src/views/Zones.vue"])),
                .init(
                    taskId: "CC-1419", title: "Keep the board's filters in the address", state: "Done",
                    goal: "A filtered board can be shared: its filters live in the address.", status: "modified", source: .reported,
                    recordedAt: iso(-5 * 3600), files: .init(rows: ["apps/dashboard/src/views/Board.vue"])),
                .init(taskId: "CC-1350", status: "added", source: .git, recordedAt: iso(-9 * 86_400), files: .init(rows: ["apps/dashboard/src/views/Files.vue"])),
            ]))
    }

    /// The folder's history at the core's caps: 40 tasks, each with eight files and more,
    /// and more tasks than the page holds.
    static func longFileHistory() -> PageView.FileHistory {
        let tasks: [PageView.FileTask] = (0..<40).map(longFileTask)
        return PageView.FileHistory(path: folder, folder: true, tasks: .init(rows: tasks, leftOut: 12))
    }

    static func longFileTask(_ index: Int) -> PageView.FileTask {
        let files: [String] = (0..<8).map { "apps/dashboard/src/views/deep/in/the/tree/ViewNumber\(index)-\($0).vue" }
        let goal: String = String(
            repeating: "A goal long enough to wrap more than once at the smallest window, as the task was opened for it. ", count: 3)
        let seconds: Double = Double(-index * 7_200 - 60)
        return PageView.FileTask(
            taskId: "CC-\(1_400 - index)", title: "A task that changed the folder, number \(index), with a title that runs long", state: index % 4 == 0 ? "In Progress" : "Done",
            goal: goal, status: "modified", source: index % 5 == 0 ? .reported : .git, recordedAt: iso(seconds),
            files: .init(rows: files, leftOut: 4))
    }

    // MARK: - A Done task's whole history

    /// CC-9, Done: a short spec, its newest events with older ones on the board, and its
    /// audit record not read yet.
    public static func doneTaskPage() -> PageView.TaskPage {
        PageView.TaskPage(
            id: doneTask, title: "Read the core's version at start", state: "Done", priority: .medium,
            goal: "The app reads the core's version as it starts it, and says so when the two do not match.",
            branch: "task/CC-9-read-the-core-s-version", owner: "agent", createdAt: iso(-9 * 86_400), updatedAt: iso(-3 * 86_400),
            criteria: .init(rows: [.init(text: "The menu says which core runs.", checkedBy: "owner@example.com", checkedAt: iso(-3 * 86_400))]),
            files: .init(rows: [.init(path: "app/Sources/CCCoreLink/CoreProcess.swift", status: "modified")]),
            note: .init(kind: .handIn, at: iso(-4 * 86_400), author: "agent", parts: [.init(part: .done, items: .init(rows: ["The menu names the core."]))]),
            history: .init(
                rows: [
                    .init(at: iso(-3 * 86_400), head: "In Review → Done", note: "closed", by: "owner@example.com"),
                    .init(at: iso(-4 * 86_400), head: "In Progress → In Review", note: "handed in", by: "agent"),
                    .init(at: iso(-4 * 86_400 - 600), head: "mutation · Edit", note: "app/Sources/CCCoreLink/CoreProcess.swift", by: "agent"),
                    .init(at: iso(-5 * 86_400), head: "Gate passed, grant issued", note: "expires in 4 h · zones: app", by: "owner@example.com"),
                ], more: true))
    }

    /// CC-9 with as much history as the page holds, 200 events paged back from its newest, which
    /// are not listed (CC-73), with older ones on the board; and its audit records read: two
    /// shown whole, an older one left out.
    static func longDoneTaskPage() -> PageView.TaskPage {
        var task = doneTaskPage()
        let events: [PageView.HistoryLine] = (0..<200).map(longEvent)
        task.history = PageView.History(rows: events, more: true, newer: true)
        task.audits = PageView.Rows(rows: [record(-3 * 86_400, by: "owner@example.com"), record(-6 * 86_400, by: "owner@example.com")], leftOut: 1)
        return task
    }

    /// CC-9 as the core reads it while both of its reads are under way: its earlier events
    /// and its audit record.
    public static func readingDoneTaskPage() -> PageView.TaskPage {
        var task = doneTaskPage()
        task.history.reading = true
        task.auditsReading = true
        return task
    }

    /// CC-9 with no events, and no audit record on the board.
    static func emptyDoneTaskPage() -> PageView.TaskPage {
        PageView.TaskPage(id: doneTask, title: "Read the core's version at start", state: "Done", priority: .noPriority, audits: .init(rows: []))
    }

    /// An audit record as the board's export prints it: its frontmatter, then its body.
    static func record(_ seconds: TimeInterval, by: String) -> PageView.AuditRecord {
        let text = """
            ---
            task: \(doneTask)
            closed_by: \(by)
            closed_at: \(iso(seconds))
            ---
            # Audit record

            Closed from In Review after the owner checked every criterion.

            - Gate: passed, grant on app for 4 h, renewed once.
            - Files: app/Sources/CCCoreLink/CoreProcess.swift (modified).
            - Review: every criterion met; nothing beyond the ask.
            """
        return PageView.AuditRecord(closedAt: iso(seconds), closedBy: by, text: text)
    }
}
