import CCBoardView
import Foundation

/// What ⌘K's panel draws and what its keys do: the app's ``FindModel``, or a catalog fixture
/// held in one state. The panel hands it each change of the field and each key; it decides
/// nothing itself.
@MainActor
public protocol FindViewModel: AnyObject {
    /// The panel's content now.
    var screen: FindScreen { get }
    /// The panel opened: an empty field, and what waits listed under it.
    func opened()
    /// The field changed.
    func type(_ query: String)
    /// Up or Down: the selection moves one row, and stops at the first and the last.
    func move(_ direction: FindMove)
    /// The pointer chose a row.
    func select(_ row: FindRow.Key)
    /// Return: the selected row's place opens, and the panel closes.
    func openSelected()
    /// A click on a row: its place opens, and the panel closes.
    func open(_ row: FindRow.Key)
    /// Escape, or the panel lost the keyboard: it closes, and keeps nothing.
    func close()
    /// Called after every change of the screen: the panel's, to draw it again.
    var onChange: (@MainActor () -> Void)? { get set }
}

extension FindViewModel {
    /// A panel held in one state, the catalog's, has nothing to ask as it opens.
    public func opened() {}
}

/// ⌘K's model (CC-24). It asks the core's `find` for the query typed and shows its answer,
/// with the sessions the Studio holds that answer the same query set among its matches
/// (CC-69), which it asks the core nothing for; a row opens its place through the Studio's own
/// ``StudioActions/open``. It holds nothing once the panel closes: every opening starts with an
/// empty field.
///
/// Each query typed gets the next sequence number, and an answer to any but the latest is
/// dropped. At most one find is under way: a query typed while one is asked waits for its
/// answer, and then only the latest of those typed meanwhile is asked, so typing never asks
/// the core more than once per answer it gives. While the core is not running, the panel
/// says so and nothing is asked.
///
/// CC-73: with `askBoards`, a line after the rows sends the field's words to the boards' own
/// search, only when the person chooses it, one search at a time; new words drop what the
/// boards found for the old ones, and an answer to words no longer in the field.
@MainActor
public final class FindModel: FindViewModel {
    /// Asks the core: the query, and how many matches.
    public typealias Ask = @Sendable (_ query: String, _ limit: Int) async throws -> Find.Answer
    /// CC-73: asks the core to send the words to each board's search. A ``FindBoardRefusal``
    /// it throws carries the core's words.
    public typealias AskBoards = @Sendable (_ query: String, _ boards: [String]) async throws -> FindBoard.Answer

    public private(set) var state = FindState() {
        didSet {
            guard state != oldValue else { return }
            onChange?()
        }
    }
    public var onChange: (@MainActor () -> Void)?

    private let ask: Ask
    private let core: @MainActor () -> StudioCore
    private let context: @MainActor () -> StudioContext
    /// What a session's start needs on this Mac (CC-60): the offer under a task in Todo.
    private let mac: @MainActor () -> MacSetup
    /// The sessions the Studio holds (CC-69), found among the core's matches.
    private let sessions: @MainActor () -> FindSessions
    private let actions: StudioActions
    private let dismiss: @MainActor () -> Void
    /// Whether the panel is open: a closed panel asks nothing, and drops every answer.
    public private(set) var isOpen = false
    /// The sequence number of the latest query: of the field's last change, or of the panel's
    /// opening or closing, each of which drops the answers to what was asked before.
    private var latest = 0
    /// The find under way, by the sequence number of the query it asked.
    private var asking: Int?
    /// Asked to search again, for what the core read since, while a find was under way: once
    /// it answers, the latest query is asked once more.
    private var again = false
    /// CC-73: the boards' search, and the sequence number of the one under way: a change of the
    /// words, or the panel's opening or closing, drops its answer.
    private let askBoards: AskBoards?
    private var boardSequence = 0

    /// A model that asks the core through `ask`, reads the core's state through `core` and the
    /// locale through `context`, opens places through `actions`, and closes the panel through
    /// `close`. `mac`: what a session's start needs on this Mac (CC-60). `sessions`: the sessions
    /// the Studio holds (CC-69); none by default. `askBoards`: the boards' search (CC-73); with
    /// none, the panel offers no line that sends the words.
    public init(
        ask: @escaping Ask, core: @escaping @MainActor () -> StudioCore, context: @escaping @MainActor () -> StudioContext,
        actions: StudioActions, close: @escaping @MainActor () -> Void, mac: @escaping @MainActor () -> MacSetup = { MacSetup() },
        sessions: @escaping @MainActor () -> FindSessions = { FindSessions() }, askBoards: AskBoards? = nil
    ) {
        self.ask = ask
        self.core = core
        self.context = context
        self.actions = actions
        self.dismiss = close
        self.mac = mac
        self.sessions = sessions
        self.askBoards = askBoards
    }

    public var screen: FindScreen {
        screen(of: state)
    }

    /// The panel for `state`, with the line that sends the words while the boards can be searched.
    private func screen(of state: FindState) -> FindScreen {
        FindPresenter.screen(state, core: core(), context: context(), mac: mac(), sessions: sessions(), searchesBoards: askBoards != nil)
    }

    /// The panel opened: an empty field, and what waits for the owner listed under it.
    public func opened() {
        isOpen = true
        latest += 1
        boardSequence += 1
        state = FindState()
        askLatest()
    }

    public func type(_ query: String) {
        let query = Self.cut(query)
        guard isOpen, query != state.query else { return }
        latest += 1
        state.query = query
        // CC-73: what the boards found answered other words, and the line sends these only once
        // the person chooses it again.
        if state.boardSearch != nil {
            boardSequence += 1
            state.boardSearch = nil
        }
        if state.selected?.kind == .search { state.selected = nil }
        askLatest()
    }

    public func move(_ direction: FindMove) {
        let screen = screen
        let keys = screen.allRows.map(\.key)
        guard !keys.isEmpty else { return }
        let index = screen.selectedIndex
        let next =
            switch direction {
            case .up: max((index ?? 0) - 1, 0)
            case .down: min((index ?? -1) + 1, keys.count - 1)
            }
        state.selected = keys[next]
    }

    public func select(_ row: FindRow.Key) {
        guard screen.allRows.contains(where: { $0.key == row }) else { return }
        state.selected = row
    }

    public func openSelected() {
        guard let row = screen.selected else { return }
        open(row)
    }

    public func open(_ row: FindRow.Key) {
        guard let found = screen.allRows.first(where: { $0.key == row }) else { return }
        // CC-73: the search line, chosen by Return or a click, is selected and sends the words,
        // and the panel stays open to show what came back, its first task selected in its place.
        if let boards = found.asks {
            state.selected = row
            searchBoards(boards)
            return
        }
        close()
        // CC-60: a session's start goes to the confirmation sheet, which sends nothing itself.
        if let offer = found.offer {
            actions.perform(offer)
        } else {
            actions.open(found.place)
        }
    }

    public func close() {
        guard isOpen else { return }
        isOpen = false
        latest += 1
        boardSequence += 1
        again = false
        state = FindState()
        dismiss()
    }

    /// What the Studio holds changed: the core started or stopped, or it read a board. An
    /// open panel draws the core's state again, and asks the latest query again, for what the
    /// core read since.
    public func studioChanged() {
        guard isOpen else { return }
        onChange?()
        guard core().isRunning else { return }
        if asking != nil {
            again = true
        } else {
            askLatest()
        }
    }

    /// Asks the latest query, unless the core cannot be asked or a find is under way, whose
    /// answer asks it.
    private func askLatest() {
        guard isOpen, asking == nil, core().isRunning else { return }
        let sequence = latest
        let query = state.query
        let ask = ask
        asking = sequence
        Task { [weak self] in
            let answer: Find.Answer?
            do {
                answer = try await ask(query, Find.rows)
            } catch {
                answer = nil
            }
            self?.answered(sequence, query: query, answer)
        }
    }

    /// An answer came: it is shown if it answers the latest query, and dropped if not; then
    /// the latest query is asked, if it was not this one.
    private func answered(_ sequence: Int, query: String, _ answer: Find.Answer?) {
        asking = nil
        guard sequence == latest, isOpen else {
            askLatest()
            return
        }
        guard let answer else {
            state.failed = true
            again = false
            return
        }
        var next = state
        next.answer = answer
        next.answeredQuery = query
        next.failed = false
        // The row the person chose stays selected while the answer holds it, or the sessions
        // found with it do. Until they choose one, the selection is the first row of each
        // answer, the best match; a choice the answer no longer holds is forgotten, and the
        // first row is selected again.
        // CC-73: the search line and what the boards found are rows too.
        if let selected = state.selected, !screen(of: next).allRows.contains(where: { $0.key == selected }) {
            next.selected = nil
        }
        state = next
        if again {
            again = false
            askLatest()
        }
    }

    // MARK: - The boards' search (CC-73)

    /// The person chose the search line: the field's words go to the boards it names, once, and
    /// the panel stays open. Nothing is sent while the same words are being searched, or while
    /// the core cannot be asked.
    private func searchBoards(_ boards: [String]) {
        guard isOpen, let askBoards, core().isRunning else { return }
        let query = state.query
        if let search = state.boardSearch, search.query == query, search.isAsking { return }
        boardSequence += 1
        let sequence = boardSequence
        state.boardSearch = FindBoardSearch(query: query, boards: boards)
        Task { [weak self] in
            let result: Result<FindBoard.Answer, FindBoardRefusal>
            do {
                result = .success(try await askBoards(query, boards))
            } catch let refusal as FindBoardRefusal {
                result = .failure(refusal)
            } catch {
                result = .failure(FindBoardRefusal(message: FindBoardRefusal.noAnswer))
            }
            self?.boardsAnswered(sequence, result)
        }
    }

    /// The boards answered: shown if the words are still the field's, and with the line chosen,
    /// the first task found is chosen in its place, which Return opens.
    private func boardsAnswered(_ sequence: Int, _ result: Result<FindBoard.Answer, FindBoardRefusal>) {
        guard isOpen, sequence == boardSequence, var search = state.boardSearch else { return }
        switch result {
        case .success(let answer): search.answer = answer
        case .failure(let refusal): search.failure = refusal.message
        }
        var next = state
        next.boardSearch = search
        if next.selected == FindPresenter.searchKey, let first = FindPresenter.boardRows(search).first {
            next.selected = first.key
        }
        state = next
    }

    /// A query cut to what the core takes, ``Find/queryLength`` UTF-16 code units, never
    /// inside a character.
    public static func cut(_ query: String) -> String {
        guard query.utf16.count > Find.queryLength else { return query }
        var cut = ""
        var units = 0
        for character in query {
            units += character.utf16.count
            guard units <= Find.queryLength else { break }
            cut.append(character)
        }
        return cut
    }
}
