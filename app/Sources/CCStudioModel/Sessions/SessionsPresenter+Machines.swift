import CCBoardView
import CCSessions
import Foundation

// The sessions page's SSH machines (CC-64): each host the person named, with its sessions in the
// board's checkouts shown as this Mac's are, the host's name on each, or why it was not read, in
// words, and when it last was; then Machines, the hosts with Remove, and a field that names
// another. Nothing here starts, stops or types into a session, on this Mac or a host, and no
// place is the console's: a session's row opens its task's page, and another board's line that
// board's sessions page.

extension SessionsPresenter {
    /// The part that lists the hosts the person named, and names another: 'Machines'.
    public static let machinesTitle = "Machines"
    /// What Machines' button says.
    public static let addHost = "Add"
    /// What each host's button says.
    public static let removeHost = "Remove"

    // MARK: - A host's sessions

    /// Each named host's part, in the order the person named them: its sessions in the board's
    /// checkouts, those with a task first, then the Leads, apart, each marked No task; then
    /// where its other sessions are, other boards counted. A host not read says why.
    static func hostSections(_ board: BoardName, state: StudioState, context: StudioContext) -> [PageSection] {
        state.machines.hosts.map { host in
            hostSection(board, host: host, read: state.machines.read(host), state: state, context: context)
        }
    }

    static func hostSection(
        _ board: BoardName, host: String, read: HostsView.Host?, state: StudioState, context: StudioContext
    ) -> PageSection {
        let id = "host \(host)"
        let title = "Sessions on \(host)"
        guard let read, read.status != .reading else {
            return PageSection(id: id, title: title, chip: hostChip(.reading), blocks: [.empty("Reading the sessions on \(host)…")])
        }
        guard read.status == .read, let sessions = read.sessions else {
            return PageSection(
                id: id, title: title, chip: hostChip(read.status),
                blocks: [.text(troubleWords(read)), .more(lastReadWords(read, context: context))])
        }
        let mine = sessions.rows.filter { $0.board == board.description }
        let byProcess = Dictionary(sessions.rows.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let boardView = state.views[board]?.view
        let row = { (session: HostsView.Session) in
            hostRow(session, host: host, board: board, boardView: boardView, sessions: byProcess, context: context)
        }
        let withTask = mine.filter { $0.task != nil }
        let leads = mine.filter { $0.task == nil }
        var blocks: [PageBlock] = []
        if mine.isEmpty { blocks.append(.empty("No session on \(host) is in a checkout of \(board) now.")) }
        if !withTask.isEmpty { blocks += [.subheading("With a task"), .rows(withTask.map(row))] }
        if !leads.isEmpty { blocks += [.subheading("Leads"), .rows(leads.map(row))] }
        let elsewhere = hostElsewhere(board, host: host, rows: sessions.rows, state: state, context: context)
        if !elsewhere.isEmpty { blocks += [.subheading("Elsewhere on \(host)"), .rows(elsewhere)] }
        if sessions.leftOut > 0 {
            let left = sessions.leftOut
            blocks.append(
                .more(
                    left == 1
                        ? "1 more session on \(host) is not listed here"
                        : "\(StudioPresenter.number(left, context)) more sessions on \(host) are not listed here"))
        }
        blocks.append(.more(lastReadWords(read, context: context)))
        return PageSection(id: id, title: title, count: StudioPresenter.number(mine.count, context), blocks: blocks)
    }

    /// A host's session: where it runs and what, its task and the task's state on the board,
    /// since when it runs, the grant's time left, and who started it, under the host's name. A
    /// session with a task opens the task's page; a Lead's row only reads, marked No task.
    static func hostRow(
        _ session: HostsView.Session, host: String, board: BoardName, boardView: BoardView.Snapshot?,
        sessions: [Int: HostsView.Session], context: StudioContext
    ) -> PageRow {
        let folder = folderName(session.cwd)
        let engine = engineName(session.engine)
        var lines: [String] = []
        if let task = session.task {
            lines.append(([task] + [boardState(task, in: boardView)].compactMap { $0 } + [engine]).joined(separator: " · "))
        } else {
            lines.append("\(session.branch.map { "On \($0)" } ?? "On no branch") · \(engine)")
        }
        lines.append(runningWords(session, context: context))
        if let task = session.task, let grant = boardView?.inProgress?.rows.first(where: { $0.id == task })?.grant {
            lines.append(StudioPresenter.grant(grant, now: context.now).text)
        }
        var voiceOverMore = ""
        if session.startedBy == .lead {
            lines.append(startedByLead)
            if let lead = session.lead.flatMap({ sessions[$0] }) { voiceOverMore = ". Its Lead: \(folderName(lead.cwd))" }
        }
        let tag = session.task == nil ? Chip(text: noTask, tone: .neutral) : nil
        // VoiceOver reads the lines as sentences, with commas for the dots between their parts.
        let heard = ([folder, "on \(host)"] + [tag?.text].compactMap { $0 }).joined(separator: ", ")
        let said = lines.map { $0.replacingOccurrences(of: " · ", with: ", ") }.joined(separator: ". ")
        var row = PageRow(
            id: "\(host) \(session.pid)", eyebrow: host, title: folder, lines: lines, code: [session.cwd],
            voiceOver: "\(heard). \(said)\(voiceOverMore). In \(session.cwd)", place: session.task.map { .task(board, $0) })
        row.tag = tag
        return row
    }

    /// Since when a host's session runs: 'Running for 9 min'; 'Running' when the core gave no
    /// time the app can read. ⌘K says it too (CC-69).
    static func runningWords(_ session: HostsView.Session, context: StudioContext) -> String {
        PairingPresenter.date(session.since).map { "Running for \(lasted($0, context: context))" } ?? "Running"
    }

    /// A host's other sessions, counted: on another board, whose page lists them, or in no
    /// board's folder, which no board's page lists.
    static func hostElsewhere(
        _ board: BoardName, host: String, rows: [HostsView.Session], state: StudioState, context: StudioContext
    ) -> [PageRow] {
        var found: [PageRow] = []
        let others = Dictionary(grouping: rows.filter { $0.board != nil && $0.board != board.description }) { $0.board ?? "" }
        for name in others.keys.sorted() {
            let count = sessionsWords(others[name]?.count ?? 0, context)
            if let other = BoardName(name), state.paired.contains(other) {
                found.append(
                    PageRow(
                        id: "\(host) board \(name)", eyebrow: host, title: name, lines: [count],
                        voiceOver: "\(name): \(count) in its checkouts on \(host)", place: .sessions(other)))
            } else {
                found.append(
                    PageRow(
                        id: "\(host) board \(name)", eyebrow: host, title: name, lines: ["\(count) · not paired with this Mac"],
                        voiceOver: "\(name), which is not paired with this Mac: \(count) in its checkouts on \(host)"))
            }
        }
        let nowhere = rows.filter { $0.board == nil }
        if !nowhere.isEmpty {
            let count = sessionsWords(nowhere.count, context)
            let folders = Array(Set(nowhere.map(\.cwd))).sorted()
            found.append(
                PageRow(
                    id: "\(host) no board", eyebrow: host, title: "In no board's folder", lines: [count], code: folders,
                    voiceOver: "In no board's folder on \(host): \(count), in \(folders.joined(separator: ", "))"))
        }
        return found
    }

    static func engineName(_ engine: HostsView.Engine) -> String {
        switch engine {
        case .claude: "Claude Code"
        case .codex: "Codex"
        }
    }

    /// A folder's last part, or the whole path for the root.
    static func folderName(_ path: String) -> String {
        let folder = URL(fileURLWithPath: path).lastPathComponent
        return folder.isEmpty || folder == "/" ? path : folder
    }

    // MARK: - Why a host was not read

    /// A host's state beside its name: nil once it is read.
    static func hostChip(_ status: HostsView.Status) -> Chip? {
        switch status {
        case .reading: Chip(text: "Reading", tone: .info)
        case .read: nil
        case .unreachable: Chip(text: "Unreachable", tone: .warning)
        case .keyRefused: Chip(text: "Key refused", tone: .danger)
        case .hostKeyUnknown: Chip(text: "Unknown host key", tone: .warning)
        case .hostKeyChanged: Chip(text: "Host key changed", tone: .danger)
        case .tooSlow: Chip(text: "Too slow", tone: .warning)
        case .unreadable: Chip(text: "Unreadable", tone: .danger)
        case .failed: Chip(text: "Not read", tone: .danger)
        }
    }

    /// Why the host's sessions are not shown, in words: ssh's own line, quoted, when ssh said why.
    static func troubleWords(_ read: HostsView.Host) -> String {
        let host = read.host
        let said = read.message.map { " ssh said: “\($0)”" } ?? ""
        let own = read.message.map { " \($0)" } ?? ""
        switch read.status {
        case .unreachable:
            return "CC could not reach \(host).\(said)"
        case .keyRefused:
            return "\(host) refused every key ssh offered, and CC asks for no password.\(said)"
        case .hostKeyUnknown:
            return "You keep no host key for \(host), and CC takes none on its own. Connect once from Terminal to check its key and keep it.\(said)"
        case .hostKeyChanged:
            return "The host key \(host) showed is not the one you keep for it, so ssh went no further.\(said)"
        case .tooSlow:
            return "\(host) did not answer within 15\(StudioPresenter.noBreak)s."
        case .unreadable:
            return "CC could not read what \(host) answered.\(own)"
        case .failed:
            return "CC could not read the sessions on \(host).\(own)"
        case .read, .reading:
            return ""
        }
    }

    /// When the host was last read: 'Read 8 s ago'; for one read no more, 'Last read 5 min ago ·
    /// tried 4 s ago', or 'Not read yet · tried 4 s ago'.
    static func lastReadWords(_ read: HostsView.Host, context: StudioContext) -> String {
        let readAt = read.readAt.flatMap(PairingPresenter.date)
        if read.status == .read, let readAt { return "Read \(StudioPresenter.ago(readAt, context: context))" }
        let last = readAt.map { "Last read \(StudioPresenter.ago($0, context: context))" } ?? "Not read yet"
        guard let tried = read.checkedAt.flatMap(PairingPresenter.date) else { return last }
        return "\(last) · tried \(StudioPresenter.ago(tried, context: context))"
    }

    // MARK: - Machines

    /// The hosts the person named, each with how its last read went and Remove; and the field
    /// that names another, with why the last name typed was not added.
    static func machinesSection(state: StudioState, context: StudioContext) -> PageSection {
        let machines = state.machines
        var blocks: [PageBlock] = []
        if machines.hosts.isEmpty {
            blocks.append(
                .text(
                    "Name an SSH host to see its sessions here, as you reach it with ssh in Terminal. CC reads them through /usr/bin/ssh with your own ssh config and keys, every 10\(StudioPresenter.noBreak)s while this window is open, and asks for nothing and writes nothing there."
                ))
        } else {
            blocks.append(.rows(machines.hosts.map { machineRow($0, read: machines.read($0), coreRuns: state.core.isRunning, context: context) }))
        }
        blocks.append(
            .hostEntry(
                HostEntry(
                    label: "SSH host to add to Machines", placeholder: "Host or alias, as in ssh build-box", button: addHost,
                    voiceOver: "Add the host typed to Machines", refusal: machines.refusal.map { "Not added: \(hostRefusalWords($0))" },
                    named: machines.hosts)))
        return PageSection(
            id: "machines", title: machinesTitle,
            count: machines.hosts.isEmpty ? nil : StudioPresenter.number(machines.hosts.count, context), blocks: blocks)
    }

    /// A host in Machines: how its last read went, and Remove.
    static func machineRow(_ host: String, read: HostsView.Host?, coreRuns: Bool, context: StudioContext) -> PageRow {
        let lines: [String]
        var chip: Chip?
        if !coreRuns {
            lines = ["Not read while CC's core is not running"]
        } else if let read, read.status != .reading {
            chip = hostChip(read.status)
            if read.status == .read {
                let count = read.sessions.map { $0.rows.count + $0.leftOut } ?? 0
                lines = ["\(sessionsWords(count, context).capitalizedFirstLetter) · \(lastReadWords(read, context: context).lowercasedFirstLetter)"]
            } else {
                lines = [lastReadWords(read, context: context)]
            }
        } else {
            chip = hostChip(.reading)
            lines = ["Reading its sessions…"]
        }
        // VoiceOver reads the lines as sentences, with commas for the dots between their parts.
        let heard = ([host] + [chip?.voiceOver].compactMap { $0 }).joined(separator: ", ")
        let said = lines.map { $0.replacingOccurrences(of: " · ", with: ", ") }.joined(separator: ". ")
        var row = PageRow(id: "machine \(host)", title: host, lines: lines, chip: chip, voiceOver: "\(heard). \(said)")
        row.actions = [
            ActionButton(text: removeHost, voiceOver: "Remove \(host) from Machines: CC stops reading its sessions", action: .hosts(.remove(host)))
        ]
        return row
    }

    /// Why a name typed in Machines was not added, in words.
    public static func hostRefusalWords(_ refusal: HostRefusal) -> String {
        let shown = "“\(shortened(refusal.typed))”"
        switch refusal.fault {
        case .tooLong:
            return "\(shown) is longer than the 255 characters a host's name can have."
        case .startsWithDash:
            return "\(shown) starts with a dash, as ssh's options do. CC takes a host's name or alias, and no option."
        case .notAName:
            return "\(shown) is not a host's name: letters, digits, “.”, “_” and “-”, with someone@ before them or not, neither part starting with a dot or a dash."
        case .named:
            return "\(shown) is in Machines already."
        case .full:
            return "Machines holds \(HostsView.hostsAtMost) hosts at most. Remove one to add another."
        }
    }

    /// What was typed, on one line and cut short: a person sees what they typed, not all of it.
    static func shortened(_ typed: String) -> String {
        let line = String(typed.map { character in character.isNewline || character.asciiValue.map { $0 < 0x20 || $0 == 0x7F } == true ? " " : character })
        return line.count > 60 ? "\(line.prefix(59))…" : line
    }
}

extension String {
    /// The text with its first letter a capital: '3 sessions', 'No sessions'.
    fileprivate var capitalizedFirstLetter: String {
        prefix(1).uppercased() + dropFirst()
    }

    /// The text with its first letter a small one: 'read 8 s ago'.
    fileprivate var lowercasedFirstLetter: String {
        prefix(1).lowercased() + dropFirst()
    }
}
