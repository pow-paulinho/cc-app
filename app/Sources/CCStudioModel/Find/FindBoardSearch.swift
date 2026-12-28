import CCBoardView
import Foundation

// ⌘K's search of the boards (CC-73). After the panel's rows, a line sends the words in the field
// to the paired boards' own search, the board's related?q=, and only when the person chooses
// it: nothing selects it for them, and typing never sends. Under it, what each board found, or
// why it could not, in its words; each task found opens its page. New words drop what the
// boards found for the old ones.

/// The boards' search the person chose: the words it sent, the boards it asked, and what came back.
public struct FindBoardSearch: Equatable, Sendable {
    /// The words sent, as the field held them.
    public var query: String
    /// `tenant/repo` of each board asked, in the order the line named them.
    public var boards: [String]
    /// What each board answered; nil while the core asks them.
    public var answer: FindBoard.Answer?
    /// Why the core gave no answer, in its words; nil while it asks, and once it answered.
    public var failure: String?

    public init(query: String, boards: [String], answer: FindBoard.Answer? = nil, failure: String? = nil) {
        self.query = query
        self.boards = boards
        self.answer = answer
        self.failure = failure
    }

    /// The core is asking the boards.
    public var isAsking: Bool { answer == nil && failure == nil }
}

/// Why the core gave no answer to a boards' search, in its words: what the link throws for a
/// refusal of the core's.
public struct FindBoardRefusal: Error, Equatable, Sendable {
    public let message: String

    public init(message: String) {
        self.message = message
    }

    /// What the panel says when the core did not answer at all.
    public static let noAnswer = "CC's core did not answer the boards' search: choose the line again to ask again."
}

/// A line under the search line: what a board found, or why it could not, in its words.
public struct FindBoardLine: Equatable, Sendable, Hashable {
    public let text: String
    /// The board, or the core, could not search: the line warns.
    public let failed: Bool

    public init(text: String, failed: Bool) {
        self.text = text
        self.failed = failed
    }
}

extension FindPresenter {
    /// The search line's key: one line, whatever the words.
    public static let searchKey = FindRow.Key(board: "", kind: .search, id: "")

    /// What the search line says while it waits to be chosen, and while the boards are asked.
    public static let sendsWords = "Sends your words"
    public static let searching = "Searching…"

    /// The line that sends the field's words to the boards' search: while the field holds words,
    /// the core runs, and its last answer named the boards it holds a key for. Nil otherwise.
    static func searchLine(_ state: FindState, core: StudioCore) -> FindRow? {
        let words = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard core.isRunning, !words.isEmpty, let boards = state.answer?.paired, let first = boards.first.flatMap(BoardName.init)
        else { return nil }
        let asking = state.boardSearch.map { $0.query == state.query && $0.isAsking } ?? false
        let named = boardNames(boards)
        var row = FindRow(
            key: searchKey, kind: .search, kindLabel: kindLabel(.search), code: "Search", title: "“\(words)” on \(named)",
            detail: asking ? searching : sendsWords, board: nil,
            voiceOver: asking
                ? "Searching \(named) for \(words)"
                : "Search \(named) for \(words). Sends your words to each board's own search, by meaning, files and words",
            place: .room(first))
        row.asks = boards
        return row
    }

    /// The boards, as a line names them: one, two or three by name, more by how many.
    static func boardNames(_ boards: [String]) -> String {
        switch boards.count {
        case 0: "no board"
        case 1: boards[0]
        case 2: "\(boards[0]) and \(boards[1])"
        case 3: "\(boards[0]), \(boards[1]) and \(boards[2])"
        default: "\(boards.count) boards"
        }
    }

    /// The tasks the boards found, board by board in the order they were asked, each best first,
    /// each once: each opens its page, and says which board found it while more than one was asked.
    static func boardRows(_ search: FindBoardSearch) -> [FindRow] {
        guard let answer = search.answer else { return [] }
        let showsBoard = search.boards.count > 1
        var seen: Set<FindRow.Key> = []
        return answer.results.flatMap { result -> [FindRow] in
            guard case .found(let board, let rows, _) = result, let name = BoardName(board) else { return [] }
            return rows.compactMap { found -> FindRow? in
                let key = FindRow.Key(board: board, kind: .related, id: found.taskId)
                guard !found.taskId.isEmpty, seen.insert(key).inserted else { return nil }
                let title = found.title.isEmpty ? found.taskId : found.title
                let state = found.state.isEmpty ? nil : found.state
                let why = found.why ?? (found.shared.isEmpty ? nil : "Shares \(found.shared.joined(separator: ", "))")
                let spoken = ["Found by \(board)'s search", found.taskId, title, state, why].compactMap { $0 }
                var row = FindRow(
                    key: key, kind: .related, kindLabel: kindLabel(.related), code: found.taskId, title: title, detail: state,
                    board: showsBoard ? board : nil, voiceOver: spoken.joined(separator: ", "), place: .task(name, found.taskId))
                row.why = why
                return row
            }
        }
    }

    /// One line a board once the boards answered: how many tasks it found and how it searched,
    /// or why it could not, in the board's words; or, when the core gave no answer, why.
    static func boardLines(_ search: FindBoardSearch, context: StudioContext) -> [FindBoardLine] {
        if let failure = search.failure { return [FindBoardLine(text: failure, failed: true)] }
        guard let answer = search.answer else { return [] }
        return answer.results.map { result in
            switch result {
            case .found(let board, let rows, let meaning):
                let off = meaning ? "" : ": its search by meaning is off"
                guard !rows.isEmpty else { return FindBoardLine(text: "\(board) found no task for these words\(off)", failed: false) }
                let tasks = "\(StudioPresenter.number(rows.count, context)) \(rows.count == 1 ? "task" : "tasks")"
                let how = meaning ? ", by meaning, files and words" : ", by files and words\(off)"
                return FindBoardLine(text: "\(board) found \(tasks)\(how)", failed: false)
            case .failed(let board, let message):
                let words = PairingPresenter.sentence(message)
                if words.isEmpty { return FindBoardLine(text: "\(board) could not search.", failed: true) }
                return FindBoardLine(text: words.contains(board) ? words : "\(board) could not search: \(words)", failed: true)
            }
        }
    }

    /// What VoiceOver says once the boards answered: how many tasks they found, and how many
    /// could not search. Nil while they are asked.
    static func boardSummary(_ search: FindBoardSearch, context: StudioContext) -> String? {
        if search.failure != nil { return "The boards were not searched" }
        guard let answer = search.answer else { return nil }
        let found = boardRows(search).count
        let failed = answer.results.filter { if case .failed = $0 { true } else { false } }.count
        let tasks = "The boards' search found \(StudioPresenter.number(found, context)) \(found == 1 ? "task" : "tasks")"
        guard failed > 0 else { return tasks }
        return "\(tasks), and \(StudioPresenter.number(failed, context)) \(failed == 1 ? "board" : "boards") could not search"
    }
}
