import CCFixtures
import CCSessions
import CCStudioModel
import Testing

/// A session's terminal as the catalog draws it (CC-61): its place in each of its words, on
/// CC-60's session's place, where the core lists a session in herdr-core's terminal t3.
@Suite @MainActor struct SessionTerminalCatalogTests {
    @Test func theCatalogDrawsEachOfThePlacesWordsOnce() {
        let notices = SessionTerminalFixtures.all.map(\.notice)
        #expect(
            notices == [.opening, .closing, .detached, .notListed, .herdrNotRunning, .terminalEnded, .coreSilent, .notRunnable, .failedToStart])
        #expect(Set(SessionTerminalFixtures.all.map(\.name)).count == notices.count)
        #expect(SessionTerminalFixtures.all.allSatisfy { $0.name.hasPrefix("terminal-") })
        // Each refusal of the core's has its state.
        for reason in TerminalAttach.Refusal.allCases {
            #expect(notices.contains(.refused(reason)), "\(reason)")
        }
        #expect(SessionTerminalFixtures.notice(named: "terminal-detached") == .detached)
    }

    @Test func itIsDrawnOnASessionsPlaceWhoseTerminalTheCoreListsASessionIn() throws {
        let model = StudioFixtures.model(SessionTerminalFixtures.page)
        let page = try #require(model.screen.page)
        #expect(page.place == .session(SessionStartFixtures.ccApp, SessionStartFixtures.task))
        let slot = try #require(page.terminal)
        #expect(slot.live == "t3" && slot.terminal == "t3")
    }

    @Test func aSessionStartedOutsideCCShowsNoTerminalOfCCs() throws {
        // A session in the worktree that CC did not start: the slot says to type where it runs.
        var outside = SessionStartFixtures.session
        outside.startedBy = .you
        outside.terminal = nil
        var view = SessionStartFixtures.working
        view.sessions = SessionsView.Sessions(rows: [outside])
        let model = StudioFixtures.model(SessionStartFixtures.place(state: "In Progress", sessions: view))
        let slot = try #require(model.screen.page?.terminal)
        #expect(slot.live == nil && slot.terminal == nil)
        #expect(slot.text == "This session runs in no terminal of CC's: type in the terminal it runs in.")
    }
}
