import CCBoardView
import Foundation
import Testing
@testable import CCCoreLink

// CC-72: a list shown a page at a time: the calls that name the page, and the poll that asks
// for the Board page's lists at the page each column is turned to, and for a page at the page
// its list is turned to, at once as either turns.

/// A core that answers board.list and page.view from a script, and keeps the page each was
/// asked for: its lists' revision follows the pages asked for, and each page's the page of its
/// list.
final class TurnedCore: CoreCalling, @unchecked Sendable {
    private let lock = NSLock()
    private var lists: [String] = []
    private var views: [String] = []
    private var held: [String: PageView.Place] = [:]

    /// Every board.list taken, as the pages it named ('-' for none) and the revision it held.
    var listsAsked: [String] {
        lock.withLock { lists }
    }

    /// Every page.view taken, as its page, its list's page ('-' for none) and the revision it held.
    var viewsAsked: [String] {
        lock.withLock { views }
    }

    func call<Method: CoreMethod>(
        _ method: Method.Type, _ params: Method.Params?, timeout: Duration
    ) async throws -> Method.Result {
        let encoded = try JSONEncoder().encode(params)
        let json = try answer(Method.name, encoded)
        return try JSONDecoder().decode(Method.Result.self, from: Data(json.utf8))
    }

    /// The pages a board.list named, as the test reads them: 'done=1', or '-'.
    static func said(_ pages: BoardList.Pages?) -> String {
        guard let pages, pages != .first else { return "-" }
        let names: [(BoardList.State, String)] = [
            (.triage, "triage"), (.todo, "todo"), (.inProgress, "in_progress"), (.inReview, "in_review"), (.done, "done"), (.canceled, "canceled"),
        ]
        return names.filter { pages[$0.0] > 0 }.map { "\($0.1)=\(pages[$0.0])" }.joined(separator: ",")
    }

    private func answer(_ method: String, _ params: Data) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        let decoder = JSONDecoder()
        switch method {
        case ReaderVisible.name:
            let said = try decoder.decode(ReaderVisible.Params.self, from: params)
            if !said.visible { held = [:] }
            return #"{"visible":\#(said.visible)}"#
        case BoardsStatus.name:
            return #"{"boards":[{"board":"pow/cc-app","base":"https://dash.commitcycle.com","status":"ok"}]}"#
        case BoardView.name:
            return #"{"board":"pow/cc-app","revision":"0000000000000001","unchanged":true}"#
        case BoardList.name:
            let said = try decoder.decode(BoardList.Params.self, from: params)
            let pages = Self.said(said.pages)
            lists.append("\(pages) \(said.revision ?? "-")")
            let current = Self.revision(of: pages)
            if said.revision == current {
                return #"{"board":"pow/cc-app","revision":"\#(current)","unchanged":true}"#
            }
            let list = BoardList.Snapshot(board: said.board, status: .ok, filters: said.filters ?? .unfiltered, pages: said.pages)
            let encoded = String(decoding: try JSONEncoder().encode(list), as: UTF8.self)
            return #"{"board":"pow/cc-app","revision":"\#(current)","list":\#(encoded)}"#
        case PageOpen.name:
            let said = try decoder.decode(PageOpen.Params.self, from: params)
            let page = "page-\(held.count + 1)"
            held[page] = said.place
            return #"{"page":"\#(page)"}"#
        case PageView.name:
            let said = try decoder.decode(PageView.Params.self, from: params)
            let turned = said.listPage.map(String.init) ?? "-"
            views.append("\(said.page) \(turned) \(said.revision ?? "-")")
            guard let place = held[said.page] else {
                throw CoreProcess.Failure.refused(CoreError(code: .unknownPage, message: "This core holds no page \(said.page)."))
            }
            let current = Self.revision(of: turned)
            if said.revision == current {
                return #"{"page":"\#(said.page)","revision":"\#(current)","unchanged":true}"#
            }
            let view = PageView.Snapshot(page: said.page, board: "pow/cc-app", place: place, state: .loading)
            let encoded = String(decoding: try JSONEncoder().encode(view), as: UTF8.self)
            return #"{"page":"\#(said.page)","revision":"\#(current)","view":\#(encoded)}"#
        case PageClose.name:
            let said = try decoder.decode(PageClose.Params.self, from: params)
            return #"{"page":"\#(said.page)","closed":\#(held.removeValue(forKey: said.page) != nil)}"#
        default:
            return "{}"
        }
    }

    /// A revision of sixteen hex digits that changes with what was asked for.
    static func revision(of asked: String) -> String {
        let digits = asked.unicodeScalars.map { String($0.value % 16, radix: 16) }.joined()
        return String(digits.prefix(16)).padding(toLength: 16, withPad: "0", startingAt: 0)
    }
}

extension ChangeLog {
    /// The lists published, each by the pages they hold, in order.
    var listPages: [String] {
        all.compactMap { change in
            if case .list(let list, _) = change { return TurnedCore.said(list.pages) }
            return nil
        }
    }
}

@Suite struct ListPageTests {
    let board = "pow/cc-app"

    @Test func theCallsNameThePageTurnedToAndNothingForTheFirst() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let turned = BoardList.Params(board: board, pages: BoardList.Pages(inProgress: 1, done: 2))
        #expect(String(decoding: try encoder.encode(turned), as: UTF8.self) == #"{"board":"pow\/cc-app","pages":{"done":2,"in_progress":1}}"#)
        let page = PageView.Params(page: "page-3", revision: "00000000000000a1", listPage: 1)
        #expect(String(decoding: try encoder.encode(page), as: UTF8.self) == #"{"list_page":1,"page":"page-3","revision":"00000000000000a1"}"#)
        #expect(String(decoding: try encoder.encode(PageView.Params(page: "page-3")), as: UTF8.self) == #"{"page":"page-3"}"#)
        // A page named is a page, the first named by naming none.
        var pages = BoardList.Pages.first
        pages[.done] = 2
        pages[.done] = 0
        #expect(pages == .first)
        #expect(BoardList.Pages(done: 1)[.done] == 1 && BoardList.Pages(done: 1)[.triage] == 0)
    }

    @Test func theTypedCallsSendThePagesTurnedToAndNoneForTheFirst() async throws {
        let core = TurnedCore()
        _ = try await core.boardList(board)
        _ = try await core.boardList(board, pages: .first)
        _ = try await core.boardList(board, pages: BoardList.Pages(done: 1))
        #expect(core.listsAsked == ["- -", "- -", "done=1 -"])
        let open = try await core.openPage(.requests, on: board)
        _ = try await core.pageView(open, holding: nil)
        _ = try await core.pageView(open, holding: nil, listPage: 2)
        #expect(core.viewsAsked == ["\(open) - -", "\(open) 2 -"])
    }

    @Test func thePollAsksForEachColumnAtThePageItIsTurnedToAtOnceAsItTurns() async throws {
        let core = TurnedCore()
        let poller = BoardViewPoller(core: core, interval: .milliseconds(20))
        let log = ChangeLog(poller)
        await poller.windowOpened()
        await poller.show(list: BoardList.Address(board: board))
        try await log.waitForChanges(within: waitLimit) { _ in log.listPages.count >= 1 }
        #expect(log.listPages == ["-"])
        // Turned: asked for at once, at its page, with no revision; then published.
        await poller.show(list: BoardList.Address(board: board, pages: BoardList.Pages(done: 1)))
        #expect(core.listsAsked.contains("done=1 -"))
        try await log.waitForChanges(within: waitLimit) { _ in log.listPages.count >= 2 }
        #expect(log.listPages == ["-", "done=1"])
        // Rounds ask at the page with the revision held, and publish nothing more.
        try await log.waitForChanges(within: waitLimit) { _ in
            core.listsAsked.filter { $0.hasPrefix("done=1 ") && !$0.hasSuffix(" -") }.count >= 2
        }
        #expect(log.listPages == ["-", "done=1"])
        // Back to the first: asked for at once again.
        await poller.show(list: BoardList.Address(board: board))
        try await log.waitForChanges(within: waitLimit) { _ in log.listPages.count >= 3 }
        #expect(log.listPages.last == "-")
        await poller.windowClosed()
    }

    @Test func thePollAsksForAPageAtThePageItsListIsTurnedToAtOnceAsItTurnsAndWholeAgain() async throws {
        let core = TurnedCore()
        let poller = BoardViewPoller(core: core, interval: .milliseconds(20))
        let log = ChangeLog(poller)
        let requests = PageAddress(board: board, place: .requests)
        let zones = PageAddress(board: board, place: .zones)
        await poller.windowOpened()
        await poller.show(pages: [requests])
        try await log.waitForChanges(within: waitLimit) { _ in log.pages.count >= 1 }
        #expect(core.viewsAsked.first == "page-1 - -")
        // Turned: asked for at once, at its list's page, whole, as the revision held was of
        // another page; then published.
        var before = core.viewsAsked.count
        await poller.show(listPages: [requests: 1])
        #expect(core.viewsAsked.dropFirst(before).contains("page-1 1 -"))
        try await log.waitForChanges(within: waitLimit) { _ in log.pages.count >= 2 }
        // Rounds ask at that page with the revision it answered, and publish nothing more.
        let revision = TurnedCore.revision(of: "1")
        try await log.waitForChanges(within: waitLimit) { _ in core.viewsAsked.filter { $0 == "page-1 1 \(revision)" }.count >= 2 }
        #expect(log.pages.count == 2)
        // A page the window does not show turned: nothing is asked at its page.
        await poller.show(listPages: [requests: 1, zones: 2])
        #expect(!core.viewsAsked.contains { $0.split(separator: " ")[1] == "2" })
        // Turned back to its first: asked for at once with no page named, whole again.
        before = core.viewsAsked.count
        await poller.show(listPages: [zones: 2])
        #expect(core.viewsAsked.dropFirst(before).contains("page-1 - -"))
        await poller.windowClosed()
    }
}

/// The answers of core/protocol/fixtures/page.view/ for a list turned past its first page,
/// which the core's own tests read too (CC-72).
@Suite struct ListPageFixtureTests {
    @Test(arguments: ["requests", "plan-pages"])
    func eachFixtureDecodesAndEncodesAgainToTheSameJSON(_ name: String) throws {
        let decode = try #require(CoreMessages.types["page.view.result"])
        let line = try ProtocolFiles.fixture("page.view/\(name).result")
        #expect(try ProtocolFiles.canonical(decode(line)) == ProtocolFiles.canonical(line))
    }

    @Test func theRequestsSecondPageSaysWhereItIsAndHowManyWaitOnADecision() throws {
        let page = try #require(try CoreMessages.result(of: PageView.self, from: ProtocolFiles.fixture("page.view/requests.result")).view)
        let requests = try #require(page.requests)
        #expect(requests.rows.map(\.id) == ["REQ-61"])
        #expect(requests.from == 60 && requests.leftOut == 60 && requests.total == 61)
        #expect(requests.pending == 40)
    }

    @Test func thePlansSecondPageGoesOnWithThePhaseThePageBeforeStopped() throws {
        let page = try #require(try CoreMessages.result(of: PageView.self, from: ProtocolFiles.fixture("page.view/plan-pages.result")).view)
        let plan = try #require(page.plan)
        #expect(plan.itemPages == PageView.ItemPages(at: 1, of: 2, from: 60, items: 61))
        let phase = try #require(plan.phases.rows.first)
        #expect(phase.items.rows.count == 1 && phase.items.from == 60 && phase.items.leftOut == 60)
    }
}
