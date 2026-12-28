import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// How near a task is to the gate on its page (CC-85): a task in Triage or Todo shows, after its
/// facts and what can be done with it, the part "Spec for the gate": its count, Spec n/5, as the
/// console counts it; each answer the gate would refuse, in the gate's words; once its spec is
/// complete, each zone that waits on its owner, with the request that asks; and with nothing
/// missing, that the gate would accept it now and that the board decides. A page without it,
/// after the gate or from a core before it, shows no such part.
@Suite @MainActor struct TaskPageReadinessTests {
    static let context = StudioFixtures.model(StudioState()).context

    func screen(_ name: String) throws -> PageScreen {
        try #require(StudioPresenter.screen(PageFixtures.state(.task, name), appearance: .system, context: Self.context).page)
    }

    /// The page of a task the core read as given.
    func page(_ task: PageView.TaskPage) throws -> PageScreen {
        var state = PageFixtures.state(.task, "content")
        let address = try #require(PageFixtures.place(.task).page)
        var read = PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: StudioFixtures.iso(-9))
        read.task = task
        state.receive(read)
        return try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
    }

    func part(_ page: PageScreen) throws -> PageSection {
        try #require(page.sections.first { $0.id == "readiness" }, "no readiness in \(page.sections.map(\.id))")
    }

    func rows(_ section: PageSection) -> [PageRow] {
        section.blocks.flatMap { block -> [PageRow] in
            if case .rows(let rows) = block { return rows }
            return []
        }
    }

    func texts(_ section: PageSection) -> [String] {
        section.blocks.compactMap { block in
            switch block {
            case .text(let text), .empty(let text), .more(let text), .subheading(let text): text
            default: nil
            }
        }
    }

    @Test func atTwoOfFiveItSaysTheCountAndEachAnswerItLacksInTheGatesWords() throws {
        let part = try part(try screen("gate-spec"))
        #expect(part.title == "Spec for the gate")
        #expect(part.count == "2/5")
        #expect(part.chip == Chip(text: "2 answers missing", tone: .warning))
        let gaps = [GateReadinessFixtures.gap(.nonGoals), GateReadinessFixtures.gap(.acceptanceCriteria)]
        #expect(rows(part).map(\.title) == ["What it must NOT do", "How we know it worked"])
        #expect(rows(part).map(\.lines) == gaps.map { [$0.message] })
        #expect(rows(part).allSatisfy { $0.mark == .open && $0.chip == nil })
        #expect(rows(part).map(\.voiceOver) == ["What it must NOT do: \(gaps[0].message)", "How we know it worked: \(gaps[1].message)"])
        #expect(texts(part).isEmpty)
    }

    @Test func atFiveOfFiveItListsTheZoneThatWaitsOnItsOwnerWithTheRequestThatAsks() throws {
        let part = try part(try screen("gate-waiting"))
        #expect(part.count == "5/5")
        #expect(part.chip == Chip(text: "Waiting for an owner", tone: .warning))
        #expect(texts(part) == ["A zone waits on its owner"])
        let row = try #require(rows(part).first)
        #expect(rows(part).count == 1)
        #expect(row.title == "schema")
        let words = GateReadinessFixtures.waiting(name: "Database schema", owner: "owner@example.com", request: "REQ-512", board: "pow/cc-app")
        #expect(row.lines == [words])
        #expect(row.chip == Chip(text: "REQ-512 waiting", tone: .info, voiceOver: "REQ-512 waits on the owner"))
        #expect(row.voiceOver == "schema, REQ-512 waits on the owner: \(words)")
        #expect(row.mark == nil)
    }

    @Test func readyItSaysTheGateWouldAcceptItNowAndThatTheBoardDecides() throws {
        let part = try part(try screen("gate-ready"))
        #expect(part.count == "5/5")
        #expect(part.chip == Chip(text: "Ready for the gate", tone: .success))
        #expect(rows(part).isEmpty)
        #expect(texts(part) == [GateReadinessSummary.readyNote])
        #expect(GateReadinessSummary.readyNote == "The gate would accept it now. The board decides, when the task is moved to In Progress.")
    }

    @Test func thePartComesAfterTheFactsAndWhatCanBeDoneWithTheTaskAndBeforeTheRest() throws {
        // Its facts, the moves its state allows and its Session part (CC-60), then this part.
        let first = ["details", "moves", "session"]
        for name in PageFixtures.gateTaskStateNames {
            let ids = try screen(name).sections.map(\.id)
            let index = try #require(ids.firstIndex(of: "readiness"), "\(name): \(ids)")
            #expect(ids.first == "details", "\(name): \(ids)")
            #expect(ids[..<index].allSatisfy { first.contains($0) }, "\(name): \(ids)")
            #expect(ids[(index + 1)...].allSatisfy { !first.contains($0) }, "\(name): \(ids)")
        }
    }

    @Test func whatTheCoreHasNotReadIsSaidAndNothingIsCalledReadyForIt() throws {
        var task = PageFixtures.gateTaskPage("gate-waiting")
        task.readiness = GateReadiness.Readiness(score: 5, zones: [], unread: .requests, ready: false)
        let part = try part(try page(task))
        #expect(part.chip == Chip(text: "Not known yet", tone: .neutral))
        #expect(rows(part).isEmpty)
        #expect(texts(part) == ["CC has not read where its access requests stand, so whether its owner approved a high-risk zone it declares is not known."])
    }

    @Test func aPageWithoutItAfterTheGateOrFromACoreBeforeItShowsNoSuchPart() throws {
        var task = PageFixtures.gateTaskPage("gate-ready")
        task.readiness = nil
        #expect(try page(task).sections.contains { $0.id == "readiness" } == false)
        // The task In Progress the other states draw: the core gives no readiness after the gate.
        #expect(try screen("content").sections.contains { $0.id == "readiness" } == false)
    }

    @Test func theGateStatesAreTasksBeforeTheGateAndSayWhatTheirNamesSay() throws {
        let tasks = PageFixtures.gateTaskStateNames.map(PageFixtures.gateTaskPage)
        #expect(tasks.allSatisfy { ["Triage", "Todo"].contains($0.state) })
        #expect(tasks.map { $0.readiness?.score } == [2, 5, 5])
        #expect(tasks.map { $0.readiness?.ready } == [false, false, true])
        #expect(tasks[1].readiness?.waiting.map(\.request) == ["REQ-512"])
        // The app's own words never send the person to the console; the gate's are the board's.
        for name in PageFixtures.gateTaskStateNames {
            let part = try part(try screen(name))
            var own: [String?] = [part.title, part.count, part.chip?.text]
            own += texts(part).map { $0 }
            own += rows(part).flatMap { row -> [String?] in [row.title, row.chip?.text] }
            #expect(own.compactMap { $0 }.allSatisfy { !$0.localizedCaseInsensitiveContains("console") }, "\(name)")
        }
    }
}
