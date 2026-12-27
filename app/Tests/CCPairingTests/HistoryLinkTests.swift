import CCBoardView
import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// More of a task's page (CC-33): Show earlier events and Show the audit record reach the
/// core as page.more on the page the window shows, after the pages were handed over, and
/// ask nothing of a page it does not show.
@Suite @MainActor struct HistoryLinkTests {
    let ccApp = BoardName(tenant: "pow", repo: "cc-app")!

    @Test func showMoreAsksTheCoreForMoreOfThePageTheWindowShowsAndOfNoOther() async throws {
        let core = ReaderCore(boards: ["pow/cc-app"])
        var state = StudioState(paired: [ccApp], core: .running(version: "0.1.0"))
        state.select(ccApp)
        let link = StudioLink(reader: BoardViewPoller(core: core, interval: .milliseconds(20)))
        let model = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
            actions: link.actions(open: { _ in }, showPairing: {}, setAppearance: { _ in }), state: state)
        link.feed(model)
        await link.events.opened()
        let task = Place.task(ccApp, "CC-9")
        model.open(task)
        try await until { model.state.read(task)?.state == .content }
        model.actions.showMore(task, .audits)
        model.actions.showMore(task, .history)
        await link.pagesHanded()
        #expect(core.calls.filter { $0.hasPrefix(PageMore.name) } == ["\(PageMore.name) page-1 audits", "\(PageMore.name) page-1 history"])
        // The poll read the page again at once after each.
        let views = core.calls.filter { $0 == PageView.name }.count
        #expect(views >= 3, "\(core.calls)")
        // A page the window does not show asks nothing.
        model.actions.showMore(.task(ccApp, "CC-404"), .history)
        await link.pagesHanded()
        #expect(core.calls.filter { $0.hasPrefix(PageMore.name) }.count == 2)
        await link.events.closed()
        // Nor once the window has closed.
        model.actions.showMore(task, .history)
        await link.pagesHanded()
        #expect(core.calls.filter { $0.hasPrefix(PageMore.name) }.count == 2)
    }

    /// Waits up to 5 seconds for `condition`.
    func until(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            try #require(ContinuousClock.now < deadline, "never got there")
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
