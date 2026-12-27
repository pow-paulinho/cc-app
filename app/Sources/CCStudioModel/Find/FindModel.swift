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
@MainActor
public final class FindModel: FindViewModel {
    /// Asks the core: the query, and how many matches.
    public typealias Ask = @Sendable (_ query: String, _ limit: Int) async throws -> Find.Answer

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

    /// A model that asks the core through `ask`, reads the core's state through `core` and the
    /// locale through `context`, opens places through `actions`, and closes the panel through
    /// `close`. `mac`: what a session's start needs on this Mac (CC-60). `sessions`: the sessions
    /// the Studio holds (CC-69); none by default.
    public init(
        ask: @escaping Ask, core: @escaping @MainActor () -> StudioCore, context: @escaping @MainActor () -> StudioContext,
        actions: StudioActions, close: @escaping @MainActor () -> Void, mac: @escaping @MainActor () -> MacSetup = { MacSetup() },
        sessions: @escaping @MainActor () -> FindSessions = { FindSessions() }
    ) {
        self.ask = ask
        self.core = core
        self.context = context
        self.actions = actions
        self.dismiss = close
        self.mac = mac
        self.sessions = sessions
    }

    public var screen: FindScreen {
        FindPresenter.screen(state, core: core(), context: context(), mac: mac(), sessions: sessions())
    }

    /// The panel opened: an empty field, and what waits for the owner listed under it.
    public func opened() {
        isOpen = true
        latest += 1
        state = FindState()
        askLatest()
    }

    public func type(_ query: String) {
        let query = Self.cut(query)
        guard isOpen, query != state.query else { return }
        latest += 1
        state.query = query
        askLatest()
    }

    public func move(_ direction: FindMove) {
        let screen = screen
        let keys = screen.rows.map(\.key)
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
        guard screen.rows.contains(where: { $0.key == row }) else { return }
        state.selected = row
    }

    public func openSelected() {
        guard let row = screen.selected else { return }
        open(row)
    }

    public func open(_ row: FindRow.Key) {
        guard let found = screen.rows.first(where: { $0.key == row }) else { return }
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
        let running = core().isRunning
        if let selected = state.selected,
            !FindPresenter.rows(
                answer, query: query, mac: running ? mac() : nil, sessions: running ? sessions() : FindSessions(), context: context()
            ).contains(where: { $0.key == selected })
        {
            next.selected = nil
        }
        state = next
        if again {
            again = false
            askLatest()
        }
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
