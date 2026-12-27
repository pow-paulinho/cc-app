import CCBoardView
import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// CC-72: a list turned with its Previous or Next reaches the core through the link as the page
/// of what the window shows: a page's list as page.view's list page, a column of the Board page
/// as board.list's pages. Nothing else is asked, and nothing is asked once the window closes.
@Suite @MainActor struct ListPageLinkTests {
    let ccApp = BoardName(tenant: "pow", repo: "cc-app")!

    /// A core that answers the window's reads, and keeps the page each list was asked for.
    final class Core: CoreCalling, @unchecked Sendable {
        private let lock = NSLock()
        private var pages: [PageView.Place] = []
        private var views: [String] = []
        private var lists: [String] = []

        /// Every page.view, as its page and its list's page, '-' for none.
        var viewsAsked: [String] {
            lock.withLock { views }
        }

        /// Every board.list, as the page of its Done column, '-' for none.
        var listsAsked: [String] {
            lock.withLock { lists }
        }

        func call<Method: CoreMethod>(_ method: Method.Type, _ params: Method.Params?, timeout: Duration) async throws -> Method.Result {
            let encoded = try JSONEncoder().encode(params)
            let json = try answer(Method.name, encoded)
            return try JSONDecoder().decode(Method.Result.self, from: Data(json.utf8))
        }

        private func answer(_ method: String, _ params: Data) throws -> String {
            lock.lock()
            defer { lock.unlock() }
            let decoder = JSONDecoder()
            switch method {
            case ReaderVisible.name:
                let said = try decoder.decode(ReaderVisible.Params.self, from: params)
                return #"{"visible":\#(said.visible)}"#
            case BoardsStatus.name:
                return #"{"boards":[{"board":"pow/cc-app","base":"https://dash.commitcycle.com","status":"ok"}]}"#
            case PageOpen.name:
                pages.append(try decoder.decode(PageOpen.Params.self, from: params).place)
                return #"{"page":"page-\#(pages.count)"}"#
            case PageView.name:
                let said = try decoder.decode(PageView.Params.self, from: params)
                views.append("\(said.page) \(said.listPage.map(String.init) ?? "-")")
                guard let index = Int(said.page.dropFirst("page-".count)), pages.indices.contains(index - 1) else {
                    throw CoreProcess.Failure.refused(CoreError(code: .unknownPage, message: "This core holds no page \(said.page)."))
                }
                let view = PageView.Snapshot(
                    page: said.page, board: "pow/cc-app", place: pages[index - 1], state: .content, lastOkAt: "2026-12-12T09:55:00.000Z")
                let encoded = String(decoding: try JSONEncoder().encode(view), as: UTF8.self)
                return #"{"page":"\#(said.page)","revision":"00000000000000\#(said.listPage ?? 0)\#(index)","view":\#(encoded)}"#
            case PageClose.name:
                let page = try decoder.decode(PageClose.Params.self, from: params).page
                return #"{"page":"\#(page)","closed":true}"#
            case BoardList.name:
                let said = try decoder.decode(BoardList.Params.self, from: params)
                let done = said.pages?.done
                lists.append(done.map(String.init) ?? "-")
                let list = BoardList.Snapshot(board: said.board, status: .ok, filters: said.filters ?? .unfiltered, pages: said.pages)
                let encoded = String(decoding: try JSONEncoder().encode(list), as: UTF8.self)
                return #"{"board":"pow/cc-app","revision":"000000000000000\#(done ?? 0)","list":\#(encoded)}"#
            case BoardView.name:
                return #"{"board":"pow/cc-app","revision":"0000000000000001","unchanged":true}"#
            default:
                return "{}"
            }
        }
    }

    @Test func aListTurnedReachesTheCoreAsThePageOfItsListAndAColumnAsThePagesOfTheBoardsLists() async throws {
        let core = Core()
        var state = StudioState(paired: [ccApp], core: .running(version: "0.1.0"))
        state.select(ccApp)
        let link = StudioLink(reader: BoardViewPoller(core: core, interval: .seconds(60)))
        let model = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
            actions: link.actions(open: { _ in }, showPairing: {}, setAppearance: { _ in }), state: state)
        link.feed(model)
        await link.events.opened()
        // The access requests' page, at its first page, then its second.
        let requests = Place.requests(ccApp)
        model.open(requests)
        try await until { model.state.read(requests)?.state == .content }
        #expect(!core.viewsAsked.isEmpty && core.viewsAsked.allSatisfy { $0 == "page-1 -" })
        model.turn(.list(requests, page: 1))
        #expect(model.state.read(requests)?.updating == true)
        await link.pagesHanded()
        #expect(core.viewsAsked.last == "page-1 1")
        try await until { model.state.read(requests)?.updating == false }
        // Back to its first.
        model.turn(.list(requests, page: 0))
        await link.pagesHanded()
        #expect(core.viewsAsked.last == "page-1 -")

        // The Board page: a column turned asks for the lists at its page.
        model.back()
        model.open(.board(ccApp))
        await link.pagesHanded()
        try await until { core.listsAsked == ["-"] }
        model.turn(.column(ccApp, .done, page: 2))
        #expect(model.screen.page?.lastRead == "Updating…")
        await link.pagesHanded()
        #expect(core.listsAsked == ["-", "2"])
        // The answer is the page turned to, so the Board page no longer says it is updating.
        try await until { model.state.lists[ccApp]?.pages == BoardList.Pages(done: 2) }
        #expect(model.state.pages(of: ccApp) == BoardList.Pages(done: 2))
        #expect(model.screen.page?.lastRead == "Not read yet")

        // Once the window closes, a turn asks nothing.
        await link.events.closed()
        model.turn(.column(ccApp, .done, page: 1))
        await link.pagesHanded()
        #expect(core.listsAsked == ["-", "2"])
    }
}
