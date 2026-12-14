import Foundation
import Testing
@testable import CCCoreLink

/// The app's pages (CC-21): page.open, page.view and page.close, their types, and the real
/// core reading them from the stub board.
@Suite struct PageTests {
    @Test func theFixturesPageReadsAsItsTypes() throws {
        let result = try CoreMessages.result(of: PageView.self, from: ProtocolFiles.fixture("page.view.result"))
        let page = try #require(result.view)
        #expect(page.place == .task("CC-14"))
        #expect(page.state == .unreachable)
        #expect(page.lastOkAt == "2026-12-11T18:40:02.120Z")
        let task = try #require(page.task)
        #expect(task.priority == .high)
        #expect(task.criteria.rows.first?.checkedBy == "owner@example.com")
        #expect(task.criteria.rows.map(\.evidence) == ["RenderScreens draws 14 states at both sizes.", "StudioTests.readingOrder.", nil])
        #expect(task.zones.rows == [PageView.TaskZone(id: "app", mode: .write), PageView.TaskZone(id: "core", mode: .read)])
        #expect(task.note?.kind == .reply)
        #expect(task.note?.parts.map(\.part) == [.done, .verification])
        #expect(task.prs.rows == [PageView.PullRequest(number: 41, title: "CC-14: The Studio window", state: .open)])
        #expect(task.history.more)
        #expect(task.history.rows.first?.head == "mutation · Edit")
        if case .granted(let expires, let zones) = task.grant {
            #expect(expires == "2026-12-12T02:30:00.000Z")
            #expect(zones.rows.map(\.id) == ["app"])
        } else {
            Issue.record("the grant is \(task.grant)")
        }
    }

    @Test(arguments: [
        #"{"id":"CC-1","kind":"task"}"#, #"{"id":"P-1","kind":"plan"}"#, #"{"kind":"requests"}"#, #"{"kind":"zones"}"#,
        #"{"kind":"plans"}"#,
    ])
    func aPlaceEncodesAsTheCoreWritesIt(_ json: String) throws {
        // Keys sorted, as CoreMessages.encode writes them.
        let place = try JSONDecoder().decode(PageView.Place.self, from: Data(json.utf8))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(String(decoding: try encoder.encode(place), as: UTF8.self) == json)
    }

    @Test func aPlaceOfAnotherKindFailsTheMessage() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(PageView.Place.self, from: Data(#"{"kind":"settings"}"#.utf8))
        }
    }

    /// One answer of each kind of page, as the core writes them: each decodes, and encodes
    /// again to the same JSON.
    @Test(arguments: [
        #"{"id":1,"result":{"page":"page-1","revision":"0123456789abcdef","view":{"page":"page-1","board":"pow/cc-app","place":{"kind":"requests"},"state":"content","updating":false,"last_ok_at":"2026-12-11T18:00:00.000Z","requests":{"rows":[{"id":"REQ-2","task_id":"CC-2","task_title":"The core","zone_id":"core","zone_name":"The core","mode":"write","reason":"It reads the board.","alternative":"","requested_by":"agent","state":"pending","created_at":"2026-12-11T17:00:00.000Z"},{"id":"REQ-1","task_id":"CC-9","zone_id":"brand","mode":"read","reason":"Old.","alternative":"Read less.","requested_by":"agent","state":"denied","decided_by":"owner@example.com","decided_at":"2026-12-11T16:00:00.000Z"}],"left_out":0}}}}"#,
        #"{"id":2,"result":{"page":"page-2","revision":"0123456789abcdef","view":{"page":"page-2","board":"pow/cc-app","place":{"kind":"zones"},"state":"refused","updating":true,"message":"pow/cc-app answered in a shape this app cannot read.","last_ok_at":"2026-12-11T18:00:00.000Z","zones":{"rows":[{"id":"core","name":"The core","risk":"high","owner":"owner@example.com","default_policy":"read-only","paths":{"rows":["core/**"],"left_out":3}}],"left_out":0}}}}"#,
        #"{"id":3,"result":{"page":"page-3","revision":"0123456789abcdef","view":{"page":"page-3","board":"pow/cc-app","place":{"kind":"plans"},"state":"content","updating":false,"plans":{"rows":[{"id":"P-1","title":"CC for Mac","state":"closed","outcome":"achieved","counts":{"unfiled":0,"open":1,"in_progress":2,"in_review":0,"stale":0,"declared":0,"proved":3,"items":6,"unplanned":1,"holds":0,"proposals":0},"current_phase":"Phase 2","updated_at":"2026-12-11T18:00:00.000Z"}],"left_out":0}}}}"#,
        #"{"id":4,"result":{"page":"page-4","revision":"0123456789abcdef","view":{"page":"page-4","board":"pow/cc-app","place":{"kind":"plan","id":"P-1"},"state":"content","updating":false,"plan":{"id":"P-1","title":"CC for Mac","state":"active","goal":"All of CC.","owner":"owner@example.com","current_phase":"two","counts":{"unfiled":0,"open":1,"in_progress":2,"in_review":0,"stale":0,"declared":0,"proved":3,"items":6,"unplanned":1,"holds":0,"proposals":0},"phases":{"rows":[{"key":"two","heading":"Phase 2 · The window","goal":"Show it.","complete":false,"items":{"rows":[{"key":"window","ref":"2.1","text":"The window","state":"in_review","why":"CC-4 is In Review","tasks":{"rows":[{"task_id":"CC-4","title":"The window","state":"In Review","current":true}],"left_out":0}}],"left_out":2}}],"left_out":0},"unplanned":{"rows":[{"task_id":"CC-9","title":"A fix","state":"Done"}],"left_out":0}}}}}"#,
        #"{"id":5,"result":{"page":"page-5","revision":"0123456789abcdef","view":{"page":"page-5","board":"pow/cc-app","place":{"kind":"task","id":"CC-404"},"state":"not_found","updating":false}}}"#,
        #"{"id":6,"result":{"page":"page-6","revision":"0123456789abcdef","unchanged":true}}"#,
    ])
    func eachKindOfPageDecodesAndEncodesAgainToTheSameJSON(_ line: String) throws {
        let decode = try #require(CoreMessages.types["page.view.result"])
        let again = try decode(Data(line.utf8))
        #expect(try ProtocolFiles.canonical(again) == ProtocolFiles.canonical(Data(line.utf8)))
    }

    @Test func aPageTheCoreNoLongerHoldsIsUnknownPage() throws {
        let line = Data(#"{"id":7,"error":{"code":"unknown_page","message":"This core holds no page page-3: it was closed."}}"#.utf8)
        #expect(throws: CoreError(code: .unknownPage, message: "This core holds no page page-3: it was closed.")) {
            try CoreMessages.result(of: PageView.self, from: line)
        }
    }
}

/// The real core reads pages from the stub board, one at a time with the other tests that do.
@Suite(.serialized) struct PageReaderTests {
    func waitForPage(
        _ core: some CoreCalling, _ page: String, within limit: Duration = .seconds(20),
        until done: (PageView.Snapshot) -> Bool
    ) async throws -> PageView.Snapshot {
        let deadline = ContinuousClock.now + limit
        while true {
            let answer = try await core.pageView(page, timeout: .seconds(20))
            if let view = answer.view, done(view) { return view }
            try #require(ContinuousClock.now < deadline, "the page never got there: \(answer)")
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func theTypedCallsOpenReadAndClosePagesThroughTheRealCore() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let board = stub.credential
        let executable = try #require(Fixtures.realCore)
        let supervisor = CoreSupervisor(
            policy: CoreSupervisor.Policy(startTimeout: .seconds(20)), boards: { [board] }, now: { ContinuousClock.now }
        ) { CoreProcess(executable: executable) }
        await supervisor.start()
        #expect(try await supervisor.readerVisible(true) == true)

        let task = try await supervisor.openPage(.task("CC-4"), on: stub.board)
        let view = try await waitForPage(supervisor, task) { $0.state == .content }
        let facts = try #require(view.task)
        #expect(facts.title == "The window")
        #expect(facts.state == "In Review")
        #expect(facts.criteria.rows == [
            PageView.Criterion(text: "It shows the board.", evidence: "The Studio shows it."),
            PageView.Criterion(text: "It reads nothing it does not show.", checkedBy: "owner@example.com", checkedAt: facts.criteria.rows.last?.checkedAt),
        ])
        #expect(facts.note?.parts.map(\.part) == [.done, .verification])
        #expect(facts.files.rows == [PageView.File(path: "app/Sources/Studio.swift", status: "added")])
        #expect(facts.prs.rows.map(\.state) == [.open])
        #expect(facts.history.rows.first?.head == "In Progress → In Review")

        let plan = try await supervisor.openPage(.plan("P-1"), on: stub.board)
        let planView = try await waitForPage(supervisor, plan) { $0.state == .content }
        #expect(planView.plan?.phases.rows.map(\.heading) == ["Phase 1 · The reader", "Phase 2 · The window"])
        let requests = try await supervisor.openPage(.requests, on: stub.board)
        #expect(try await waitForPage(supervisor, requests) { $0.state == .content }.requests?.rows.first?.taskTitle == "The reader")
        let missing = try await supervisor.openPage(.task("CC-404"), on: stub.board)
        #expect(try await waitForPage(supervisor, missing) { $0.state != .loading }.state == .notFound)

        // Asked with the revision it holds, the app gets no page.
        let held = try await supervisor.pageView(task)
        #expect(try await supervisor.pageView(task, holding: held.revision).unchanged == true)
        #expect(try await supervisor.closePage(requests))
        #expect(try await supervisor.closePage(requests) == false)
        // The window closes: every page goes.
        #expect(try await supervisor.readerVisible(false) == false)
        await #expect(throws: CoreProcess.Failure.self) { try await supervisor.pageView(task) }
        await #expect(
            throws: CoreProcess.Failure.refused(CoreError(code: .unknownBoard, message: "This core holds no key for pow/other."))
        ) { try await supervisor.openPage(.zones, on: "pow/other") }
        #expect(try await stub.requests().allSatisfy { $0.method == "GET" })
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
    }
}
