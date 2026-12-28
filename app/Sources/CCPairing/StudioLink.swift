import CCBoardView
import CCCoreLink
import CCStudioModel
import Foundation

/// The Studio's link to the core, as the app makes it and the window tests make it too: the
/// window's events go to the board reader, ⌘R and Retry ask the core to read a board, and
/// the reader's views and the boards the core holds go to the model. Nothing here reads a
/// board: only the core does.
@MainActor
public final class StudioLink {
    /// The board reader, while the build has a core.
    public let reader: BoardViewPoller?
    /// The end of each hand-over of the boards to the core: the supervisor's.
    private let handOvers: AsyncStream<[String]?>?
    private weak var model: StudioModel?
    private let again: Duration
    private let tries: Int
    /// Each board's ask under way, until the core has answered it.
    private var asking: [BoardName: Task<Void, Never>] = [:]
    /// The pages last handed to the reader.
    private var shownPages: [PageAddress] = []
    /// The rows of each board last handed to the reader.
    private var askedRows: [BoardName: BoardView.ListRows] = [:]
    /// The board's lists last handed to the reader (CC-31).
    private var shownList: BoardList.Address?
    /// The page each open page's list was turned to, last handed to the reader (CC-72).
    private var shownListPages: [PageAddress: Int] = [:]
    /// The last hand-over to the reader, which the next waits for: they arrive in order.
    private var handing: Task<Void, Never>?
    /// The lists of an owner's administration last read for the page on top (CC-41).
    private var shownAdmin: AdminShown?
    /// The last read of those lists, which the next waits for.
    private var adminReading: Task<Void, Never>?

    /// A link through `reader`, told by `handOvers` when the core was handed the boards. An
    /// ask the core answers too_soon, its board's last read having started within 20
    /// seconds, is made again `again` later, at most `tries` times in all: 6 times 5 seconds
    /// covers the 20.
    public init(
        reader: BoardViewPoller?, handOvers: AsyncStream<[String]?>? = nil, askAgainAfter again: Duration = .seconds(5),
        tries: Int = 6
    ) {
        self.reader = reader
        self.handOvers = handOvers
        self.again = again
        self.tries = max(tries, 1)
    }

    /// The window's events, each to the reader, in the order they came.
    public var events: StudioWindowEvents {
        let reader = reader
        return StudioWindowEvents(
            opened: { await reader?.windowOpened() },
            cameForward: { await reader?.windowCameForward() },
            closed: { await reader?.windowClosed() })
    }

    /// The Studio's ten actions: places, the pairing window, the appearance, the
    /// Notifications window, the confirmation of a decision, the pasteboard (CC-35), saving an
    /// export (CC-36), CC-38's forms, the sessions page's open panel (CC-57) and Machines' Add and
    /// Remove (CC-64) as the app gives them, and reading a board again and more of a task's page
    /// (CC-33) through this link.
    public func actions(
        open: @escaping @MainActor @Sendable (Place) -> Void, showPairing: @escaping @MainActor @Sendable () -> Void,
        setAppearance: @escaping @MainActor @Sendable (Appearance) -> Void,
        showNotifications: @escaping @MainActor @Sendable () -> Void = {},
        decide: @escaping @MainActor @Sendable (ProposedWrite) -> Void = { _ in },
        pasteboard: (any Pasteboard)? = nil,
        exportBoard: @escaping @MainActor @Sendable (BoardName) -> Void = { _ in },
        compose: @escaping @MainActor @Sendable (TaskFormKind) -> Void = { _ in },
        plan: @escaping @MainActor @Sendable (PlanStep) -> Void = { _ in },
        // CC-57: the sessions page's open panel, as the app gives it.
        choose: @escaping @MainActor @Sendable (MacChoice) -> Void = { _ in },
        // CC-64: Machines' Add and Remove, as the app gives them.
        hosts: @escaping @MainActor @Sendable (HostChange) -> Void = { _ in }
    ) -> StudioActions {
        StudioActions(
            open: open, readAgain: { [weak self] board in self?.readAgain(board) }, showPairing: showPairing,
            setAppearance: setAppearance, showNotifications: showNotifications, decide: decide,
            showMore: { [weak self] place, part in self?.showMore(of: place, part) },
            copy: { text in pasteboard?.copy(text) }, exportBoard: exportBoard, compose: compose, plan: plan, choose: choose,
            hosts: hosts)
    }

    // MARK: - More of a page (CC-33)

    /// Asks the reader to read more of a page the window shows, after the pages the model
    /// asked for were handed to it: a task's earlier events, or its audit record; CC-73: or to
    /// show its newest events again, or another page of a list. A place that is no page asks
    /// nothing.
    public func showMore(of place: Place, _ part: MoreOfPage) {
        guard let reader, let address = place.page else { return }
        let (asked, from) = Self.more(part)
        let previous = handing
        handing = Task {
            await previous?.value
            await reader.more(address, part: asked, from: from)
        }
    }

    /// What `page.more` asks for a page's part: the part, and for a list the row whose page it
    /// shows (CC-73).
    static func more(_ part: MoreOfPage) -> (part: PageMore.Part, from: Int?) {
        switch part {
        case .history: (.history, nil)
        case .audits: (.audits, nil)
        case .newest: (.newest, nil)
        case .rows(let list, let from):
            switch list {
            case .files: (.files, from)
            case .related: (.related, from)
            case .overlaps: (.overlaps, from)
            case .tasks: (.tasks, from)
            }
        }
    }

    /// Hands the model every change the reader publishes, the boards the core holds as each
    /// of its rounds says them, and the end of each hand-over, from now on; and hands the
    /// reader the pages the window shows and the rows each room asked for, each time they
    /// change. Each stream ends with what publishes it.
    public func feed(_ model: StudioModel) {
        self.model = model
        model.observe { [weak self, weak model] in
            guard let model else { return }
            self?.follow(model.state)
        }
        follow(model.state)
        if let handOvers {
            Task { [weak model] in
                for await boards in handOvers {
                    model?.handedOver(boards)
                }
            }
        }
        guard let reader else { return }
        let changes = reader.changes
        let holdings = reader.holdings
        Task { [weak model] in
            for await change in changes {
                switch change {
                case .view(let view, _): model?.received(view)
                case .page(let page, _): model?.received(page)
                case .removed(let board): model?.removed(board)
                case .list(let list, _): model?.received(list)
                }
            }
        }
        Task { [weak model] in
            for await boards in holdings {
                model?.coreHolds(boards)
            }
        }
    }

    /// Hands the reader what the window shows of the state, when it changed: the pages open
    /// over the room, the one on top last, and how many rows each room's lists ask for.
    private func follow(_ state: StudioState) {
        guard let reader else { return }
        // CC-72: the page each open page's list is turned to, before the pages themselves, so
        // that the reader asks for a page at its list's page from the first.
        let listPages = state.listPages
        if listPages != shownListPages {
            shownListPages = listPages
            let previous = handing
            handing = Task {
                await previous?.value
                await reader.show(listPages: listPages)
            }
        }
        let pages = state.openPages
        if pages != shownPages {
            shownPages = pages
            let previous = handing
            handing = Task {
                await previous?.value
                await reader.show(pages: pages)
            }
        }
        // The Board page's lists, with the filters chosen (CC-31).
        let list = state.listShown
        if list != shownList {
            shownList = list
            let previous = handing
            handing = Task {
                await previous?.value
                await reader.show(list: list)
            }
        }
        for board in Set(state.rows.keys).union(askedRows.keys) where state.rows[board] != askedRows[board] {
            let rows = state.rows[board]
            askedRows[board] = rows
            let previous = handing
            handing = Task {
                await previous?.value
                await reader.rows(rows ?? BoardView.ListRows(), of: board.description)
            }
        }
        followAdmin(state)
    }

    // MARK: - An owner's administration (CC-41)

    /// Reads the lists the page on top shows with the person's session, each time they, the
    /// person or the generation change: the members' page's members, the machines' page's
    /// machines and members. The core reads each once; nothing reads them while no such page
    /// is on top.
    private func followAdmin(_ state: StudioState) {
        let shown = state.adminShown
        guard shown != shownAdmin else { return }
        shownAdmin = shown
        guard let reader, let shown else { return }
        let previous = adminReading
        adminReading = Task { [weak self] in
            await previous?.value
            for list in shown.lists {
                let answer: AdminRead.Answer
                do {
                    answer = try await reader.readAdmin(shown.board.description, list: list)
                } catch {
                    answer = AdminRead.Answer(
                        board: shown.board.description, list: list, status: .failed,
                        message: "\(CoreTrouble.describe(error)) Nothing was read.")
                }
                // CC-42: the plan is read with a person's session; what comes back once they
                // signed out, or another person signed in, is not kept.
                if list == .entitlement, self?.shownAdmin != shown { continue }
                self?.model?.receivedAdmin(answer)
            }
        }
    }

    /// Waits until every read of the lists of an owner's administration is over.
    public func adminReadsDone() async {
        while let current = adminReading {
            await current.value
            if adminReading == current { return }
        }
    }

    /// Waits until the reader has been handed every page and row the model asked for.
    public func pagesHanded() async {
        while let current = handing {
            await current.value
            if handing == current { return }
        }
    }

    /// ⌘R or Retry: the core reads the board now. Retry shows it is working from the press
    /// until the read the core started is over, as the poll finds it, or until the core
    /// answers without one, paused, not paired, hidden or a board it does not hold, and Retry
    /// is as it was. An ask the core answers too_soon is made again until a read starts. A
    /// press while an ask is under way asks nothing more.
    public func readAgain(_ board: BoardName) {
        guard let reader, asking[board] == nil else { return }
        model?.asked(board)
        let again = again
        let tries = tries
        asking[board] = Task { [weak self] in
            var outcome: BoardRefresh.Outcome?
            for ask in 1...tries {
                outcome = try? await reader.refresh(board.description)
                guard outcome == .tooSoon, ask < tries else { break }
                try? await Task.sleep(for: again)
            }
            // The read's views, if any come, show it under way and how it went; one that ends
            // as the last one did sends none, so the poll says when it is over.
            if outcome == .reading { await reader.readEnded(board.description) }
            self?.answered(board)
        }
    }

    private func answered(_ board: BoardName) {
        asking[board] = nil
        model?.answered(board)
    }

    /// Waits until the core has answered every ask under way, and each read it started is over.
    public func asksAnswered() async {
        while let ask = asking.values.first {
            await ask.value
        }
    }
}
