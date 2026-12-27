import CCBoardView
import Foundation

// The pages of CC-33 in the console's words and order (Audit.vue, Files.vue and
// TaskActivity.vue): the audit trail, the files changed most recently, one file's history,
// and on a task's page its earlier events and its audit record. Each row that names a task
// opens its page in the app, and each file its history; nothing here writes.

extension PagePresenter {
    // MARK: - The head of a page

    static func historyHeader(_ place: Place) -> (eyebrow: String, title: String, what: String) {
        switch place {
        case .audit(let board, _): (board.description, "Audit trail", "the audit trail")
        case .files(let board, _): (board.description, "File history", "the file history")
        case .file(let board, let path): ("\(board) · File history", path, "the history of \(path)")
        default: ("", "", "")
        }
    }

    /// What a page says whose place the core would not send to the board: a search or a path
    /// with a character it does not send. The core says so with no words of the board's.
    static func historyRefused(_ place: Place) -> PageEmpty {
        if case .file = place {
            return PageEmpty(
                title: "CC cannot ask about this path",
                text: "The core sends no path with a line break, a control character or what looks like a key. Ask about another one.",
                isNotFound: true)
        }
        return PageEmpty(
            title: "CC cannot send this search",
            text: "The core sends no search with a line break, a control character or what looks like a key. Search for something else.",
            isNotFound: true)
    }

    /// What the audit trail, the recent files or a file's history says with nothing in it, as
    /// the console says it; nil for any other page, or one with something to show.
    static func historyEmpty(_ place: Place, facts: PageView.Snapshot?) -> PageEmpty? {
        switch place {
        case .audit(_, let query):
            guard let audit = facts?.audit, audit.rows.rows.isEmpty, audit.rows.leftOut == 0, query.earlier.isEmpty, query.cursor == nil,
                !query.isFiltered
            else { return nil }
            return PageEmpty(
                title: "Nothing recorded yet",
                text: "The trail fills itself the first time the gate runs — every block, escalation and close lands here without anybody writing it down.")
        case .files(_, let query):
            guard let files = facts?.recentFiles, files.rows.rows.isEmpty, files.rows.leftOut == 0, query.earlier.isEmpty, query.cursor == nil
            else { return nil }
            return PageEmpty(title: "No files recorded yet", text: recordedWhen)
        case .file:
            guard let file = facts?.file, file.tasks.rows.isEmpty, file.tasks.leftOut == 0 else { return nil }
            return PageEmpty(
                title: "No task has recorded touching \(file.path)\(file.folder ? " or anything under it" : "")", text: recordedWhen)
        default:
            return nil
        }
    }

    /// Where the files' history comes from.
    static let recordedWhen = "Files are recorded at the hand-in and the close: cycle submit, cc_submit with files, and the close."

    /// The parts of the audit trail, the recent files or a file's history; nil for any other page.
    static func historySections(_ place: Place, facts: PageView.Snapshot?, context: StudioContext) -> [PageSection]? {
        switch place {
        case .audit(let board, let query):
            guard let audit = facts?.audit else { return nil }
            return historyEmpty(place, facts: facts) == nil ? auditSections(audit, query: query, board: board, context: context) : []
        case .files(let board, let query):
            guard let files = facts?.recentFiles else { return nil }
            return historyEmpty(place, facts: facts) == nil ? recentFileSections(files, query: query, board: board, context: context) : []
        case .file(let board, _):
            guard let file = facts?.file else { return nil }
            return historyEmpty(place, facts: facts) == nil ? fileSections(file, board: board, context: context) : []
        default:
            return nil
        }
    }

    // MARK: - The audit trail

    /// The console's words for each kind's total, in its order.
    public static func auditLabel(_ kind: PageView.AuditKind) -> String {
        switch kind {
        case .block: "blocks"
        case .reverted: "reverts"
        case .accessRequested: "escalations"
        case .accessApproved: "approvals"
        case .accessDenied: "refusals"
        case .close: "closes"
        }
    }

    /// The console's tone for each kind: blocks and reverts warn, escalations inform,
    /// approvals and closes succeed, refusals are danger.
    public static func auditTone(_ kind: PageView.AuditKind) -> PageTone {
        switch kind {
        case .block, .reverted: .warning
        case .accessRequested: .info
        case .accessApproved, .close: .success
        case .accessDenied: .danger
        }
    }

    /// How many tasks match, as the board counts them: it stops at 10,000.
    static func auditCount(_ count: Int, _ context: StudioContext) -> String {
        count >= 10_000 ? "\(StudioPresenter.number(10_000, context))+" : StudioPresenter.number(count, context)
    }

    /// The totals, which filter by kind; then the search, which history and the order, the
    /// tasks, each opening its page, and where the page is.
    static func auditSections(_ page: PageView.AuditPage, query: AuditQuery, board: BoardName, context: StudioContext) -> [PageSection] {
        let totals = PageView.AuditKind.allCases.map { kind in
            let value = page.totals[kind]
            let isSelected = query.kind == kind
            var asked = query.first
            asked.kind = isSelected ? nil : kind
            let count = StudioPresenter.number(value, context)
            return PageChoice(
                id: "total-\(kind.rawValue)", label: auditLabel(kind), count: count, tone: auditTone(kind), isSelected: isSelected,
                place: value > 0 || isSelected ? .audit(board, asked) : nil,
                voiceOver: "\(count) \(auditLabel(kind))" + (isSelected ? ", the tasks shown" : ""))
        }
        var blocks: [PageBlock] = [
            .search(
                PageSearch(
                    target: .audit(board, query), label: "Search tasks with history", placeholder: "Search task or title", text: query.search)),
            .choices(
                [(false, "All history"), (true, "Notable only")].map { notable, label in
                    var asked = query.first
                    asked.notableOnly = notable
                    return PageChoice(
                        id: notable ? "history-notable" : "history-all", label: label, isSelected: query.notableOnly == notable,
                        place: .audit(board, asked), voiceOver: "Which history to show: \(label)")
                }),
            .choices(
                [(PageView.AuditSort.notable, "Most notable"), (.recent, "Most recent")].map { sort, label in
                    var asked = query.first
                    asked.sort = sort
                    return PageChoice(
                        id: "sort-\(sort.rawValue)", label: label, isSelected: query.sort == sort, place: .audit(board, asked),
                        voiceOver: "Sort tasks: \(label)")
                }),
        ]
        let rows = page.rows.rows.map { row in auditRow(row, board: board, context: context) }
        if rows.isEmpty, page.rows.leftOut == 0, query.earlier.isEmpty {
            blocks.append(.empty("No task matches"))
            blocks.append(
                .choices([
                    PageChoice(id: "clear", label: "Clear the filter", isSelected: false, place: .audit(board, AuditQuery(sort: query.sort)))
                ]))
            return [totalsSection(totals), PageSection(id: "tasks", title: "Tasks with history", blocks: blocks)]
        }
        blocks.append(rows.isEmpty ? .empty("No tasks") : .rows(rows))
        if page.rows.leftOut > 0 {
            blocks.append(.more(cutLine(page.rows.leftOut, of: "tasks", context: context)))
        }
        let end = query.start + page.rows.rows.count + page.rows.leftOut - 1
        let range = rows.isEmpty && page.rows.leftOut == 0
            ? "No tasks"
            : "\(StudioPresenter.number(query.start, context))–\(StudioPresenter.number(end, context)) of \(auditCount(page.count, context)) tasks"
        blocks.append(
            .pager(
                PagePager(
                    label: range, previous: query.previous.map { .audit(board, $0) },
                    next: page.next.map { .audit(board, query.next($0)) })))
        return [totalsSection(totals), PageSection(id: "tasks", title: "Tasks with history", blocks: blocks)]
    }

    static func totalsSection(_ totals: [PageChoice]) -> PageSection {
        PageSection(id: "totals", title: "Recorded totals", blocks: [.choices(totals)])
    }

    /// A task with history: its id and title, how many events and when the last was, how
    /// many notable; it opens the task's page.
    static func auditRow(_ row: PageView.AuditRow, board: BoardName, context: StudioContext) -> PageRow {
        let events = "\(StudioPresenter.number(row.total, context)) \(row.total == 1 ? "event" : "events")"
        let last = row.lastAt.flatMap(PairingPresenter.date).map { "last \(StudioPresenter.ago($0, context: context))" }
        let line = [events, last].compactMap { $0 }.joined(separator: " · ")
        let notable = row.notable > 0 ? "\(StudioPresenter.number(row.notable, context)) notable" : nil
        return PageRow(
            id: row.id, eyebrow: row.id, title: row.title, lines: [line], chip: notable.map { Chip(text: $0, tone: .warning) },
            voiceOver: "\(row.id), \(row.title). \(line.replacingOccurrences(of: " · ", with: ", "))" + (notable.map { ", \($0)" } ?? ""),
            place: .task(board, row.id))
    }

    /// What a page says of the rows the core cut to fit its line: they are on the board, and
    /// the console lists them.
    static func cutLine(_ leftOut: Int, of noun: String, context: StudioContext) -> String {
        "\(StudioPresenter.number(leftOut, context)) more \(noun) on this page not listed here: the console lists them."
    }

    // MARK: - The files' history

    /// A path to ask about, and the files changed most recently, each opening its history.
    static func recentFileSections(_ page: PageView.RecentFiles, query: FilesQuery, board: BoardName, context: StudioContext) -> [PageSection] {
        let ask = PageSection(
            id: "why", title: "Which tasks changed a file, and why",
            blocks: [
                .search(
                    PageSearch(
                        target: .file(board), label: "File or folder path", placeholder: "src/billing/charge.ts, or src/billing/ for a folder",
                        button: "Why?"))
            ])
        let rows = page.rows.rows.enumerated().map { index, file in
            let name = file.path.split(separator: "/").last.map(String.init) ?? file.path
            let by = "Last changed by \(file.taskId) \(file.title)"
            let tasks = "\(StudioPresenter.number(file.tasks, context)) \(file.tasks == 1 ? "task" : "tasks")"
            let when = file.recordedAt.flatMap(PairingPresenter.date).map { StudioPresenter.ago($0, context: context) }
            let line = [tasks, when].compactMap { $0 }.joined(separator: " · ")
            return PageRow(
                id: "recent-\(index)", title: name, lines: [by, line], code: [file.path],
                voiceOver: "\(file.path). Last changed by \(file.taskId), \(file.title). \(line.replacingOccurrences(of: " · ", with: ", ")). Opens its history",
                place: .file(board, file.path))
        }
        var blocks: [PageBlock] = [rows.isEmpty ? .empty("No files") : .rows(rows)]
        if page.rows.leftOut > 0 {
            blocks.append(.more(cutLine(page.rows.leftOut, of: "files", context: context)))
        }
        let shown = page.rows.rows.count + page.rows.leftOut
        let end = query.start + shown - 1
        let range = shown == 0
            ? "No files"
            : "\(StudioPresenter.number(query.start, context))–\(StudioPresenter.number(end, context))"
                + (page.next == nil ? " of \(StudioPresenter.number(end, context))" : "") + " files"
        blocks.append(
            .pager(
                PagePager(
                    label: range, previous: query.previous.map { .files(board, $0) }, next: page.next.map { .files(board, query.next($0)) })))
        return [ask, PageSection(id: "recent", title: "Recent files", blocks: blocks)]
    }

    /// The tasks that changed a file, or anything under a folder, newest first: why, where
    /// each stands, and for a folder the files it changed. Each opens the task's page.
    static func fileSections(_ file: PageView.FileHistory, board: BoardName, context: StudioContext) -> [PageSection] {
        let rows = file.tasks.rows.map { task in
            let state = task.state ?? "?"
            let when = task.recordedAt.flatMap(PairingPresenter.date).map { StudioPresenter.ago($0, context: context) }
            var lines: [String] = []
            if let goal = task.goal { lines.append("Why: \(goal)") }
            if let when { lines.append(when.uppercasedFirst) }
            if file.folder, task.files.leftOut > 0 {
                lines.append("\(StudioPresenter.number(task.files.leftOut, context)) more files not listed here")
            }
            if task.source == .reported { lines.append("Files reported by the agent, not taken from a git diff.") }
            let title = task.title ?? task.taskId
            return PageRow(
                id: "task-\(task.taskId)", eyebrow: task.taskId, title: title, lines: lines, code: file.folder ? task.files.rows : [],
                chip: Chip(text: state, tone: tone(ofTask: state), voiceOver: "State: \(state)"),
                voiceOver: ([task.taskId, title, state] + lines).joined(separator: ". "), place: .task(board, task.taskId))
        }
        var blocks: [PageBlock] = [.rows(rows)]
        if file.tasks.leftOut > 0 {
            blocks.append(.more(cutLine(file.tasks.leftOut, of: "tasks", context: context)))
        }
        return [
            PageSection(
                id: "tasks", title: file.folder ? "Tasks that changed anything under it" : "Tasks that changed it",
                count: StudioPresenter.number(file.tasks.rows.count + file.tasks.leftOut, context), blocks: blocks)
        ]
    }

    // MARK: - A task's whole history

    /// Under a task's events: Show earlier events while the board holds older ones, Loading…
    /// while the core reads them, and once the page holds all it can, its 200 events or as
    /// many as fit the core's line, that the console shows the whole history.
    static func earlierEvents(_ task: PageView.TaskPage, board: BoardName, shown: Int, context: StudioContext) -> [PageBlock] {
        let place = Place.task(board, task.id)
        if task.history.reading == true {
            return [.button(PageButton(label: "Loading…", action: .showMore(place, .history), isBusy: true, voiceOver: "Loading earlier events"))]
        }
        if task.history.full == true {
            return [.more("The newest \(StudioPresenter.number(shown, context)) events: the page holds no more of them. The console shows the whole history.")]
        }
        guard task.history.more else { return [] }
        return [.button(PageButton(label: "Show earlier events", action: .showMore(place, .history)))]
    }

    /// A Done task's audit record: Show the audit record, then the records its close wrote,
    /// newest first, whole as the board's export prints them; nil for a task not Done.
    static func auditRecords(_ task: PageView.TaskPage, board: BoardName, context: StudioContext) -> PageSection? {
        guard task.state == "Done" else { return nil }
        let place = Place.task(board, task.id)
        if task.auditsReading == true {
            return PageSection(
                id: "audits", title: "Audit record",
                blocks: [.button(PageButton(label: "Loading…", action: .showMore(place, .audits), isBusy: true, voiceOver: "Loading the audit record"))])
        }
        guard let audits = task.audits else {
            return PageSection(
                id: "audits", title: "Audit record",
                blocks: [.button(PageButton(label: "Show the audit record", action: .showMore(place, .audits)))])
        }
        guard !audits.rows.isEmpty || audits.leftOut > 0 else {
            return PageSection(id: "audits", title: "Audit record", blocks: [.empty("The board holds no audit record for this task.")])
        }
        var blocks: [PageBlock] = []
        for record in audits.rows {
            let when = record.closedAt.flatMap(PairingPresenter.date).map { StudioPresenter.ago($0, context: context) }
            blocks.append(.subheading((["Closed", when].compactMap { $0 } + ["by \(record.closedBy)"]).joined(separator: " ")))
            blocks.append(.text(record.text))
        }
        if audits.leftOut > 0 {
            let more = StudioPresenter.number(audits.leftOut, context)
            blocks.append(.more("\(more) older \(audits.leftOut == 1 ? "record" : "records") not listed here: the board's export holds them."))
        }
        let total = audits.rows.count + audits.leftOut
        return PageSection(
            id: "audits", title: total > 1 ? "Audit records" : "Audit record", count: total > 1 ? StudioPresenter.number(total, context) : nil,
            blocks: blocks)
    }
}
