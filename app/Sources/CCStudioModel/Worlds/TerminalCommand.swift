import CCBoardView
import Foundation

/// What the cc> line answers a line typed in it (CC-63): words, and the intent it emits, if any.
public struct TerminalAnswer: Equatable, Sendable {
    /// What the line says back: a line, or help's few.
    public let words: String
    /// What it emits: a place to open or a world to show. Nil for help, and for what the line
    /// does not understand.
    public let intent: WorldIntent?
    /// Whether the words say what the line did not understand, which the view draws in the
    /// warning tone.
    public let isRefusal: Bool

    public init(words: String, intent: WorldIntent? = nil, isRefusal: Bool = false) {
        self.words = words
        self.intent = intent
        self.isRefusal = isRefusal
    }
}

/// The cc> line's commands (CC-63): `open <task>`, `board <name>` and `world <name>`, each of
/// which opens a place or shows a world, and `help`, which lists them. The line is not a
/// terminal: it runs no program and sends nothing to a session. A command it does not know, or a
/// word a command does not take, it says so of, and emits nothing.
///
/// It reads only the world's screen: a task is opened on the board whose lists, sessions or
/// events name it, or on the one board paired, which says whether it has the task.
public enum TerminalCommand {
    /// What the line shows before what the person types.
    public static let prompt = "cc>"
    /// What VoiceOver calls the line.
    public static let label = "Command line"
    /// What the empty line shows.
    public static let placeholder = "Type help for the commands"
    /// What VoiceOver reads after the line's name: what it takes.
    public static let hint = "Opens a task, a board or a world: open, board, world or help"

    /// A line answered, as the cc> line shows it over its answer: 'cc> open CC-14'.
    public static func echo(_ line: String) -> String {
        "\(prompt) \(line.split(whereSeparator: \.isWhitespace).joined(separator: " "))"
    }

    /// The answer to a line typed: nil for one with no words, which does nothing.
    public static func answer(_ line: String, in screen: WorldScreen) -> TerminalAnswer? {
        let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return nil }
        let rest = Array(words.dropFirst())
        switch first.lowercased() {
        case "open": return open(rest, in: screen)
        case "board": return board(rest, in: screen)
        case "world": return world(rest)
        case "help": return rest.isEmpty ? help(screen) : refuse("help takes no more words: type help.")
        default: return refuse("\(first) is not a command. Type help for the commands.")
        }
    }

    /// The commands, one a line, as help lists them: what each takes, then what it does.
    public static func help(_ screen: WorldScreen) -> TerminalAnswer {
        let board = example(screen)
        // A task of the board chosen, else of any board.
        let boards = screen.boards.filter(\.isFocus) + screen.boards.filter { !$0.isFocus }
        let task = boards.lazy.flatMap { ($0.working?.items ?? []) + ($0.waiting?.items ?? []) }.first?.task ?? "CC-14"
        let lines = [
            ("open <task>", "opens a task's page: open \(task)"),
            ("board <name>", "opens a board's Board page: board \(board)"),
            ("world <name>", "shows a world: \(worldNames)"),
            ("help", "lists these commands"),
        ]
        // What each takes in a column of its own, as wide as the widest, the grid's gap after it.
        let width = lines.map(\.0.count).max() ?? 0
        return TerminalAnswer(
            words: lines.map { $0.0 + String(repeating: " ", count: width - $0.0.count + TerminalLayout.gap) + $0.1 }
                .joined(separator: "\n"))
    }

    // MARK: - The commands

    /// `open <task>`, or `open <task> on <board>`: the task's page.
    static func open(_ words: [String], in screen: WorldScreen) -> TerminalAnswer {
        guard let typed = words.first else { return refuse("Say which task: open CC-14.") }
        guard let id = taskId(typed) else { return refuse("\(typed) is not a task's id, such as CC-14.") }
        if words.count == 3, words[1].lowercased() == "on" {
            switch board(named: words[2], in: screen) {
            case .found(let board): return opening(id, on: board)
            case .refused(let words): return refuse(words)
            }
        }
        guard words.count == 1 else { return refuse("open takes a task, and its board after on: open \(id) on \(example(screen)).") }
        guard !screen.boards.isEmpty else { return refuse("No board is paired with this Mac.") }
        let holding = boards(holding: id, in: screen)
        if holding.count == 1 { return opening(id, on: holding[0]) }
        if holding.count > 1 {
            return refuse("\(id) is on \(listed(holding.map(\.description))). Say which: open \(id) on \(holding[0]).")
        }
        // On the one board paired, its page says whether the board has the task.
        if screen.boards.count == 1 { return opening(id, on: screen.boards[0].board) }
        return refuse("\(id) is in no list CC holds. Say its board: open \(id) on \(example(screen)).")
    }

    /// `board <name>`: the board's Board page.
    static func board(_ words: [String], in screen: WorldScreen) -> TerminalAnswer {
        guard let typed = words.first else { return refuse("Say which board: board \(example(screen)).") }
        guard words.count == 1 else { return refuse("board takes one board's name: board \(example(screen)).") }
        switch board(named: typed, in: screen) {
        case .found(let board): return TerminalAnswer(words: "Opening \(board)'s Board page", intent: .open(.board(board)))
        case .refused(let words): return refuse(words)
        }
    }

    /// `world <name>`: the world shown.
    static func world(_ words: [String]) -> TerminalAnswer {
        guard let typed = words.first else { return refuse("Say which world: \(worldNames).") }
        guard words.count == 1 else { return refuse("world takes one world's name: \(worldNames).") }
        guard let world = World.allCases.first(where: { $0.name.lowercased() == typed.lowercased() }) else {
            return refuse("No world is named \(typed). The worlds: \(worldNames).")
        }
        return TerminalAnswer(words: "Showing \(world.name)", intent: .show(world))
    }

    // MARK: - Words and names

    /// What a board's name, typed, names.
    enum Named {
        case found(BoardName)
        case refused(String)
    }

    /// The paired board a name names: its whole name, tenant and repo, in any case, or its repo
    /// alone where no other paired board has that repo.
    static func board(named typed: String, in screen: WorldScreen) -> Named {
        let wanted = typed.lowercased()
        if let board = screen.boards.first(where: { $0.name.lowercased() == wanted }) { return .found(board.board) }
        let byRepo = screen.boards.filter { $0.board.repo.lowercased() == wanted }
        if byRepo.count == 1 { return .found(byRepo[0].board) }
        if byRepo.count > 1 {
            return .refused("\(typed) is the name of \(listed(byRepo.map(\.name))). Say which: board \(byRepo[0].name).")
        }
        return .refused("No board named \(typed) is paired with this Mac.")
    }

    /// The paired boards whose lists, sessions or events the screen holds name the task.
    static func boards(holding task: String, in screen: WorldScreen) -> [BoardName] {
        screen.boards.map(\.board).filter { board in
            let lists = screen.boards.filter { $0.board == board }.flatMap { ($0.waiting?.items ?? []) + ($0.working?.items ?? []) }
            return lists.contains { $0.task == task } || screen.sessions.rows.contains { $0.board == board && $0.task == task }
                || screen.events.rows.contains { $0.board == board && $0.task == task }
        }
    }

    /// A task's id as a board writes it, from what was typed: letters and digits, a dash and a
    /// number, CC-14, in any case. Nil for anything else.
    static func taskId(_ typed: String) -> String? {
        let parts = typed.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let head = parts[0].first, head.isASCII, head.isLetter,
            parts[0].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }), !parts[1].isEmpty,
            parts[1].allSatisfy({ $0.isASCII && $0.isNumber })
        else { return nil }
        return typed.uppercased()
    }

    /// 'rooms, office, orbit or terminal': the worlds a person can show, as they type them.
    static var worldNames: String {
        listed(World.allCases.map { $0.name.lowercased() }, or: true)
    }

    /// A board's name for an example: the board the person chose, else the first paired.
    static func example(_ screen: WorldScreen) -> String {
        (screen.boards.first(where: \.isFocus) ?? screen.boards.first)?.name ?? "pow/cc-app"
    }

    /// 'a, b and c', or with `or`, 'a, b or c'.
    static func listed(_ items: [String], or: Bool = false) -> String {
        guard let last = items.last else { return "" }
        guard items.count > 1 else { return last }
        return "\(items.dropLast().joined(separator: ", ")) \(or ? "or" : "and") \(last)"
    }

    static func opening(_ task: String, on board: BoardName) -> TerminalAnswer {
        TerminalAnswer(words: "Opening \(task) on \(board)", intent: .open(.task(board, task)))
    }

    static func refuse(_ words: String) -> TerminalAnswer {
        TerminalAnswer(words: words, isRefusal: true)
    }
}
