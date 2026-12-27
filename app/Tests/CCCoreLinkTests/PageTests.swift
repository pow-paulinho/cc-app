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
        #expect(task.prs.rows == [PageView.PullRequest(number: 41, title: "CC-14: The Studio window", state: .open, verified: true)])
        // CC-35: the parts of a task's page beyond the drawer.
        #expect(task.mode == .standard && task.timeBox == nil && !task.triageDraft && task.suggestion == nil)
        #expect(task.expectedFiles.rows == ["app/Sources/CCForMacUI/Studio/**"])
        #expect(task.criteria.rows.map(\.proof?.verdict) == [.pass, .fail, nil])
        #expect(task.criteria.rows.first?.proof == PageView.CriterionProof(verdict: .pass, note: "Drawn in light and dark.", captures: 1))
        #expect(task.plan == PageView.TaskPlan(
            id: "P-1", title: "CC for Mac", state: "active", rev: 3, phase: "The Studio", item: .init(ref: "11", text: "The Studio window")))
        #expect(task.proof == PageView.Proof(
            verdict: .fail, verifier: "verifier", by: "agent", at: "2026-12-11T18:20:00.000Z",
            summary: "Two of three criteria met; Tab order fails.", captures: 1))
        #expect(task.attention == nil && task.signals.isEmpty)
        #expect(task.grantDetails == PageView.GrantDetails(
            branch: "task/CC-14-the-studio-window", holder: .init(path: "/Users/owner/code/cc-app", branch: "task/CC-14-the-studio-window"),
            issuedBy: "owner@example.com", issuedAt: "2026-12-11T09:14:05.000Z"))
        #expect(task.related == .read(PageView.Rows(rows: [
            PageView.RelatedTask(
                taskId: "CC-12", title: "The menu bar's list of tasks", state: "Done", why: "The menu lists the same tasks.",
                shared: ["app/Sources/CCStudioModel/StudioPresenter.swift"], via: [.files, .words])
        ])))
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
        #"{"kind":"plans"}"#, #"{"kind":"owners"}"#, #"{"kind":"settings"}"#,
    ])
    func aPlaceEncodesAsTheCoreWritesIt(_ json: String) throws {
        // Keys sorted, as CoreMessages.encode writes them.
        let place = try JSONDecoder().decode(PageView.Place.self, from: Data(json.utf8))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(String(decoding: try encoder.encode(place), as: UTF8.self) == json)
    }

    /// A task's related tasks (CC-35): not read yet, read, or failed with the core's words;
    /// a state this app does not know fails the answer.
    @Test(arguments: [
        (#"{"state":"unread"}"#, PageView.Related.unread),
        (#"{"rows":{"left_out":0,"rows":[]},"state":"read"}"#, PageView.Related.read(PageView.Rows(rows: []))),
        (#"{"message":"No.","state":"failed"}"#, PageView.Related.failed("No.")),
    ])
    func relatedTasksDecodeAndEncodeAgainAsTheCoreWritesThem(_ json: String, _ related: PageView.Related) throws {
        #expect(try JSONDecoder().decode(PageView.Related.self, from: Data(json.utf8)) == related)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(String(decoding: try encoder.encode(related), as: UTF8.self) == json)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(PageView.Related.self, from: Data(#"{"state":"asking"}"#.utf8))
        }
    }

    @Test func aPlaceOfAnotherKindFailsTheMessage() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(PageView.Place.self, from: Data(#"{"kind":"elsewhere"}"#.utf8))
        }
    }

    /// One answer of each kind of page, as the core writes them: each decodes, and encodes
    /// again to the same JSON.
    @Test(arguments: [
        #"{"id":1,"result":{"page":"page-1","revision":"0123456789abcdef","view":{"page":"page-1","board":"pow/cc-app","place":{"kind":"requests"},"state":"content","updating":false,"last_ok_at":"2026-12-11T18:00:00.000Z","requests":{"rows":[{"id":"REQ-2","task_id":"CC-2","task_title":"The core","zone_id":"core","zone_name":"The core","mode":"write","reason":"It reads the board.","alternative":"","requested_by":"agent","state":"pending","created_at":"2026-12-11T17:00:00.000Z"},{"id":"REQ-1","task_id":"CC-9","zone_id":"brand","mode":"read","reason":"Old.","alternative":"Read less.","requested_by":"agent","state":"denied","decided_by":"owner@example.com","decided_at":"2026-12-11T16:00:00.000Z"}],"left_out":0}}}}"#,
        #"{"id":2,"result":{"page":"page-2","revision":"0123456789abcdef","view":{"page":"page-2","board":"pow/cc-app","place":{"kind":"zones"},"state":"refused","updating":true,"message":"pow/cc-app answered in a shape this app cannot read.","last_ok_at":"2026-12-11T18:00:00.000Z","zones":{"rows":[{"id":"core","name":"The core","risk":"high","owner":"owner@example.com","default_policy":"read-only","paths":{"rows":["core/**"],"left_out":3},"resolution":"unknown","open":1,"waiting":0,"owner_zones":1,"owner_waiting":0,"declared":{"rows":[{"task_id":"CC-2","title":"The core","state":"In Progress","mode":"write","granted":true,"waiting":false}],"left_out":0}}],"left_out":0},"zone_owners":{"determined":false,"reason":"This board has no identity service, so who belongs to it cannot be established from here."},"tasks_read":true}}}"#,
        #"{"id":3,"result":{"page":"page-3","revision":"0123456789abcdef","view":{"page":"page-3","board":"pow/cc-app","place":{"kind":"plans"},"state":"content","updating":false,"plans":{"rows":[{"id":"P-1","title":"CC for Mac","state":"closed","outcome":"achieved","counts":{"unfiled":0,"open":1,"in_progress":2,"in_review":0,"stale":0,"declared":0,"proved":3,"items":6,"unplanned":1,"holds":0,"proposals":0},"current_phase":"Phase 2","updated_at":"2026-12-11T18:00:00.000Z"}],"left_out":0}}}}"#,
        #"{"id":4,"result":{"page":"page-4","revision":"0123456789abcdef","view":{"page":"page-4","board":"pow/cc-app","place":{"kind":"plan","id":"P-1"},"state":"content","updating":false,"plan":{"id":"P-1","title":"CC for Mac","state":"active","goal":"All of CC.","owner":"owner@example.com","current_phase":"two","counts":{"unfiled":0,"open":1,"in_progress":2,"in_review":0,"stale":0,"declared":0,"proved":3,"items":6,"unplanned":1,"holds":0,"proposals":0},"rev":3,"stage_gate":"enforce","not_yet":{"rows":["Windows"],"left_out":0},"phases":{"rows":[{"key":"two","heading":"Phase 2 · The window","goal":"Show it.","complete":false,"exit":{"rows":[{"text":"It opens","checked_by":"owner@example.com","checked_at":"2026-12-11T17:00:00.000Z"},{"text":"It reads"}],"left_out":1},"not_yet":{"rows":["Deciding"],"left_out":0},"items":{"rows":[{"key":"window","ref":"P-1#2","text":"The window","state":"in_review","why":"CC-4 is In Review","tasks":{"rows":[{"task_id":"CC-4","title":"The window","state":"In Review","current":true,"unbound":false}],"left_out":0}}],"left_out":2}}],"left_out":0},"unplanned":{"rows":[{"task_id":"CC-9","title":"A fix","state":"Done"}],"left_out":0},"holds":{"rows":[{"task_id":"CC-7","title":"Notify","state":"Todo","hold":"P-1 r3 removed item 6"}],"left_out":0},"proposals":{"rows":[{"n":2,"kind":"beyond","task_id":"CC-4","item_ref":"P-1#2","text":"- More.\n- And more.","author":"agent"}],"left_out":0},"decided":{"rows":[{"n":1,"state":"rejected","decided_by":"owner@example.com","reason":"No."}],"left_out":0},"revisions":{"rows":[{"rev":3,"author":"owner@example.com","at":"2026-12-11T16:00:00.000Z","note":"Why.","impact":{"rows":[{"task_id":"CC-7","consequence":"defer","why":"removed"},{"task_id":"CC-8","consequence":"move","why":"removed","move_to":"P-1#4"},{"task_id":"CC-9","consequence":"follow_up","why":"changed","follow_up":"CC-12"}],"left_out":1}},{"rev":1,"impact":{"rows":[],"left_out":0}}],"left_out":0}}}}}"#,
        #"{"id":8,"result":{"page":"page-8","revision":"0123456789abcdef","view":{"page":"page-8","board":"pow/cc-app","place":{"kind":"plan","id":"P-2"},"state":"content","updating":false,"plan":{"id":"P-2","title":"The first release","state":"closed","outcome":"achieved","rev":1,"stage_gate":"advise","summary":"Shipped.\nTo two boards.","counts":{"unfiled":0,"open":0,"in_progress":0,"in_review":0,"stale":0,"declared":0,"proved":0,"items":0,"unplanned":0,"holds":0,"proposals":0},"not_yet":{"rows":[],"left_out":0},"phases":{"rows":[],"left_out":0},"unplanned":{"rows":[],"left_out":0},"holds":{"rows":[],"left_out":0},"proposals":{"rows":[],"left_out":0},"decided":{"rows":[],"left_out":0},"revisions":{"rows":[],"left_out":0}}}}}"#,
        #"{"id":5,"result":{"page":"page-5","revision":"0123456789abcdef","view":{"page":"page-5","board":"pow/cc-app","place":{"kind":"task","id":"CC-404"},"state":"not_found","updating":false}}}"#,
        #"{"id":6,"result":{"page":"page-6","revision":"0123456789abcdef","unchanged":true}}"#,
    ])
    func eachKindOfPageDecodesAndEncodesAgainToTheSameJSON(_ line: String) throws {
        let decode = try #require(CoreMessages.types["page.view.result"])
        let again = try decode(Data(line.utf8))
        #expect(try ProtocolFiles.canonical(again) == ProtocolFiles.canonical(Data(line.utf8)))
    }

    /// The plan fixture: the page the core builds of an answer the board's own planView gave,
    /// every part of a plan in it (CC-30).
    @Test func thePlanFixtureDecodesWithEveryPartOfAPlan() throws {
        let fixture = try ProtocolFiles.fixture("page.view/plan.result")
        let decode = try #require(CoreMessages.types["page.view.result"])
        #expect(try ProtocolFiles.canonical(try decode(fixture)) == ProtocolFiles.canonical(fixture))
        let answer = try CoreMessages.result(of: PageView.self, from: fixture)
        let plan = try #require(answer.view?.plan)
        #expect(plan.state == .active && plan.stageGate == .enforce && plan.rev == 3 && plan.summary == nil)
        #expect(plan.notYet.rows == ["Windows and Linux", "AI code review"])
        #expect(plan.phases.rows.flatMap(\.exit.rows).contains { $0.checkedBy != nil && $0.checkedAt != nil })
        #expect(plan.phases.rows.flatMap(\.exit.rows).contains { $0.checkedBy == nil })
        #expect(plan.holds.rows.map(\.taskId) == ["CC-7"])
        #expect(plan.proposals.rows.map(\.n) == [5, 4] && plan.proposals.rows.allSatisfy { $0.itemRef == "P-1#5" })
        #expect(plan.decided.rows.map(\.state) == [.accepted, .rejected, .accepted])
        #expect(plan.revisions.rows.map(\.rev) == [3, 2, 1])
        #expect(plan.revisions.rows.first?.impact.rows.map(\.consequence) == [.deferred])
        #expect(plan.phases.rows.flatMap(\.items.rows).flatMap(\.tasks.rows).allSatisfy { $0.state != "Canceled" })
    }

    /// The task-review fixture (CC-51): a task In Review as the core builds it from the stub
    /// board, with the meta and what the board saw beside its hand-in.
    @Test func theTaskReviewFixtureDecodesWithWhatTheBoardSaw() throws {
        let fixture = try ProtocolFiles.fixture("page.view/task-review.result")
        let decode = try #require(CoreMessages.types["page.view.result"])
        #expect(try ProtocolFiles.canonical(try decode(fixture)) == ProtocolFiles.canonical(fixture))
        let task = try #require(try CoreMessages.result(of: PageView.self, from: fixture).view?.task)
        #expect(task.state == "In Review")
        #expect(task.baseSha == "4f2a9c1e8b7d6a5f4e3d2c1b0a9f8e7d6c5b4a39" && task.recordState == "In Progress")
        // A note read by its headings keeps its whole text beside its parts.
        #expect(task.note?.parts.map(\.part) == [.done, .different])
        #expect(task.note?.text == "## Done\n- The cards block.\n\n## Different from the ask\n- No carousel (D-7).")
        let packet = try #require(task.packet)
        #expect(packet.watched && packet.zonesJudged)
        #expect(packet.files.rows == [
            PageView.PacketFile(path: "docs/cards.md", status: "A", label: .asserted),
            PageView.PacketFile(path: "src/api/count.ts", status: "M", zone: "api", label: .observed, events: 1),
            PageView.PacketFile(path: "src/ui/cards.ts", status: "A", zone: "ui", declared: .write, label: .observed, events: 2),
            PageView.PacketFile(path: "src/ui/list.ts", status: "M", zone: "ui", declared: .write, label: .observed),
        ])
        #expect([packet.asserted, packet.unwitnessed, packet.unwatched] as [Int] == [1, 1, 2])
        #expect(packet.orphanClaims.rows == [PageView.OrphanClaim(n: 4, claim: "a claim for a criterion the task does not have")])
        #expect(packet.amended.rows == [
            PageView.Amendment(at: "2026-12-11T17:58:00.000Z", by: "owner@example.com", reason: "Ask amended — the goal was \"Ship the cards block (see D-12)\"")
        ])
        #expect(packet.decisions.rows == ["D-3", "D-7", "D-12", "D-69"])
    }

    /// A task's page from a core before CC-51 carries none of it, and one with a label this app
    /// does not know fails the answer.
    @Test func aPacketIsOptionalAndItsLabelsAreTheProtocols() throws {
        let fixture = try ProtocolFiles.fixture("page.view/task-review.result")
        var answer = try #require(try JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var result = try #require(answer["result"] as? [String: Any])
        var view = try #require(result["view"] as? [String: Any])
        var task = try #require(view["task"] as? [String: Any])
        let packet = try #require(task["packet"] as? [String: Any])
        for key in ["packet", "base_sha", "record_state"] { task.removeValue(forKey: key) }
        view["task"] = task
        result["view"] = view
        answer["result"] = result
        let old = try JSONSerialization.data(withJSONObject: answer)
        let read = try #require(try CoreMessages.result(of: PageView.self, from: old).view?.task)
        #expect(read.packet == nil && read.baseSha == nil && read.recordState == nil)
        var files = try #require(packet["files"] as? [String: Any])
        var rows = try #require(files["rows"] as? [[String: Any]])
        rows[0]["label"] = "verified"
        files["rows"] = rows
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(PageView.ReviewPacket.self, from: JSONSerialization.data(withJSONObject: packet.merging(["files": files]) { $1 }))
        }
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
        // CC-51: the note whole, where the task left main, its record, and what the board saw.
        #expect(facts.note?.text == "## Done\n- The window.\n\n## Verification\n- swift test")
        #expect(facts.baseSha == "4f2a9c1e8b7d6a5f4e3d2c1b0a9f8e7d6c5b4a39" && facts.recordState == "In Progress")
        let packet = try #require(facts.packet)
        #expect(packet.files.rows == [
            PageView.PacketFile(path: "core/src/reader.ts", status: "M", zone: "core", declared: .read, label: .asserted),
            PageView.PacketFile(path: "app/Sources/Studio.swift", status: "A", label: .observed, events: 1),
        ])
        #expect([packet.asserted, packet.unwitnessed, packet.unwatched] as [Int] == [1, 1, 0])
        #expect(packet.orphanClaims.rows == [PageView.OrphanClaim(n: 3, claim: "It opens from the menu bar.")])
        #expect(packet.decisions.rows == ["D-69"] && packet.amended.rows.isEmpty)

        let plan = try await supervisor.openPage(.plan("P-1"), on: stub.board)
        let planView = try await waitForPage(supervisor, plan) { $0.state == .content }
        #expect(planView.plan?.phases.rows.map(\.heading) == ["Phase 1 · The reader", "Phase 2 · The window"])
        // Every part of a plan's page comes through the real core (CC-30).
        #expect(planView.plan?.phases.rows.last?.exit.rows.map(\.checkedBy) == ["owner@example.com"])
        #expect(planView.plan?.phases.rows.last?.notYet.rows == ["Deciding from the app"])
        #expect(planView.plan?.revisions.rows.map(\.rev) == [2, 1])
        #expect(planView.plan?.revisions.rows.first?.impact.rows.map(\.consequence) == [.rebind])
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

    /// A task whose dossier carries no packet and no meta, as a board before CC-51 sends it:
    /// its page carries none of them, through the real core.
    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aTaskWithNoPacketReadsNoneOfItThroughTheRealCore() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let board = stub.credential
        let executable = try #require(Fixtures.realCore)
        let supervisor = CoreSupervisor(
            policy: CoreSupervisor.Policy(startTimeout: .seconds(20)), boards: { [board] }, now: { ContinuousClock.now }
        ) { CoreProcess(executable: executable) }
        await supervisor.start()
        #expect(try await supervisor.readerVisible(true) == true)
        let page = try await supervisor.openPage(.task("CC-2"), on: stub.board)
        let task = try #require(try await waitForPage(supervisor, page) { $0.state == .content }.task)
        #expect(task.title == "The core")
        #expect(task.packet == nil && task.baseSha == nil && task.recordState == nil)
        #expect(try await supervisor.closePage(page))
        #expect(try await stub.requests().allSatisfy { $0.method == "GET" })
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
    }
}

// MARK: - The poll's pages

/// A core that holds pages as the real one does, from a script: each page.open names a new
/// page, page.view answers its revision, and the test can make the core forget every page,
/// as one started again does, or answer for a page with another place.
final class PagedCore: CoreCalling, @unchecked Sendable {
    private let lock = NSLock()
    private var next = 0
    private var held: [String: PageView.Place] = [:]
    private var board = "pow/cc-app"
    private var revision = "00000000000000a1"
    private var taken: [String] = []
    private var crossed = false
    private var refusals: [PageView.Place: CoreError] = [:]
    private var others: [String] = []

    /// Every call taken, in order, with what it named.
    var calls: [String] {
        lock.withLock { taken }
    }

    /// The pages the core holds open.
    var open: [String: PageView.Place] {
        lock.withLock { held }
    }

    /// Every page's revision from now on.
    func set(revision: String) {
        lock.withLock { self.revision = revision }
    }

    /// The core forgets every page and names them from 1 again, as one started again does.
    func restart() {
        lock.withLock {
            held = [:]
            next = 0
        }
    }

    /// page.open refuses the place with `error` from now on; nil opens it again.
    func refuseOpen(_ place: PageView.Place, with error: CoreError?) {
        lock.withLock { refusals[place] = error }
    }

    /// The boards the core holds besides the one it reads.
    func hold(also boards: [String]) {
        lock.withLock { others = boards }
    }

    /// The next page.view answers with the zones, whatever its page is of.
    func crossNextAnswer() {
        lock.withLock { crossed = true }
    }

    func call<Method: CoreMethod>(
        _ method: Method.Type, _ params: Method.Params?, timeout: Duration
    ) async throws -> Method.Result {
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
            taken.append("\(method) \(said.visible)")
            if !said.visible { held = [:] }
            return #"{"visible":\#(said.visible)}"#
        case BoardsStatus.name:
            let boards = ([board] + others).map { #"{"board":"\#($0)","base":"https://dash.commitcycle.com","status":"ok"}"# }
            return #"{"boards":[\#(boards.joined(separator: ","))]}"#
        case BoardView.name:
            let said = try decoder.decode(BoardView.Params.self, from: params)
            taken.append("\(method) \(said.inProgressRows.map(String.init) ?? "30")/\(said.inReviewRows.map(String.init) ?? "30")")
            return #"{"board":"\#(board)","revision":"0000000000000001","unchanged":true}"#
        case PageOpen.name:
            let said = try decoder.decode(PageOpen.Params.self, from: params)
            if let refusal = refusals[said.place] {
                taken.append("\(method) \(said.place) refused")
                throw CoreProcess.Failure.refused(refusal)
            }
            next += 1
            let page = "page-\(next)"
            held[page] = said.place
            taken.append("\(method) \(said.place) \(page)")
            return #"{"page":"\#(page)"}"#
        case PageView.name:
            let said = try decoder.decode(PageView.Params.self, from: params)
            taken.append("\(method) \(said.page) \(said.revision ?? "-")")
            guard var place = held[said.page] else {
                throw CoreProcess.Failure.refused(CoreError(code: .unknownPage, message: "This core holds no page \(said.page)."))
            }
            if crossed {
                crossed = false
                place = .zones
            }
            if said.revision == revision {
                return #"{"page":"\#(said.page)","revision":"\#(revision)","unchanged":true}"#
            }
            let view = PageView.Snapshot(page: said.page, board: board, place: place, state: .loading)
            let encoded = String(decoding: try JSONEncoder().encode(view), as: UTF8.self)
            return #"{"page":"\#(said.page)","revision":"\#(revision)","view":\#(encoded)}"#
        case PageClose.name:
            let said = try decoder.decode(PageClose.Params.self, from: params)
            taken.append("\(method) \(said.page)")
            return #"{"page":"\#(said.page)","closed":\#(held.removeValue(forKey: said.page) != nil)}"#
        default:
            taken.append(method)
            return "{}"
        }
    }
}

extension ChangeLog {
    /// The pages published, each by its place and revision, in order.
    var pages: [String] {
        all.compactMap { change in
            if case .page(let view, let revision) = change { return "\(view.place) \(revision)" }
            return nil
        }
    }
}

@Suite struct PagePollTests {
    let task = PageAddress(board: "pow/cc-app", place: .task("CC-14"))
    let plan = PageAddress(board: "pow/cc-app", place: .plan("P-1"))

    func waitFor(_ log: ChangeLog, pages count: Int) async throws {
        try await log.waitForChanges(within: .seconds(5)) { _ in log.pages.count >= count }
    }

    @Test func thePollHoldsTheWindowsPagesOpenReadsTheOneOnTopAndClosesWhatTheWindowLetsGo() async throws {
        let core = PagedCore()
        let poller = BoardViewPoller(core: core, interval: .milliseconds(20))
        let log = ChangeLog(poller)
        await poller.windowOpened()
        // Shown at once, before the next round: opened and published.
        await poller.show(pages: [task])
        #expect(log.pages.count == 1 || core.calls.contains("\(PageOpen.name) task(\"CC-14\") page-1"))
        try await waitFor(log, pages: 1)
        #expect(log.pages == [#"task("CC-14") 00000000000000a1"#])
        // Rounds ask with the revision held, and publish nothing more.
        try await log.waitForChanges(within: .seconds(5)) { _ in
            core.calls.filter { $0 == "\(PageView.name) page-1 00000000000000a1" }.count >= 3
        }
        #expect(log.pages.count == 1)
        // A page over it opens; the one under stays open, unread.
        await poller.show(pages: [task, plan])
        try await waitFor(log, pages: 2)
        #expect(log.pages.last == #"plan("P-1") 00000000000000a1"#)
        #expect(core.open.values.sorted { "\($0)" < "\($1)" } == [.plan("P-1"), .task("CC-14")])
        // Back: the plan's page closes, and the task's is read again.
        await poller.show(pages: [task])
        #expect(core.open == ["page-1": .task("CC-14")])
        #expect(core.calls.filter { $0.hasPrefix(PageOpen.name) }.count == 2)
        // A change of the page is published.
        core.set(revision: "00000000000000a2")
        try await waitFor(log, pages: 3)
        #expect(log.pages.last == #"task("CC-14") 00000000000000a2"#)

        // The window closes: the core forgets the pages, and the poll asks for none.
        await poller.windowClosed()
        let calls = core.calls.count
        try await Task.sleep(for: .milliseconds(150))
        #expect(core.calls.count == calls)
        #expect(core.open.isEmpty)
        // It opens again: the page shown is opened again, and published.
        await poller.windowOpened()
        try await waitFor(log, pages: 4)
        #expect(core.open.values.map { "\($0)" } == [#"task("CC-14")"#])
        await poller.windowClosed()
    }

    @Test func aPageTheCoreNoLongerHoldsIsOpenedAgainAndOneAnsweredForAnotherPlaceToo() async throws {
        let core = PagedCore()
        let poller = BoardViewPoller(core: core, interval: .milliseconds(20))
        let log = ChangeLog(poller)
        await poller.windowOpened()
        await poller.show(pages: [plan, task])
        try await waitFor(log, pages: 1)
        // A core started again holds no page: the poll opens the one shown again.
        core.restart()
        core.set(revision: "00000000000000b1")
        try await waitFor(log, pages: 2)
        #expect(log.pages.last == #"task("CC-14") 00000000000000b1"#)
        // A new core's page of the same name, of another place: not published, and opened again.
        core.restart()
        core.set(revision: "00000000000000b2")
        _ = try await core.openPage(.zones, on: "pow/cc-app")
        core.crossNextAnswer()
        try await waitFor(log, pages: 3)
        #expect(log.pages.allSatisfy { $0.hasPrefix(#"task("CC-14")"#) }, "\(log.pages)")
        await poller.windowClosed()
    }

    @Test func aPageTheCoreWouldNotOpenSaysWhyAndIsNotAskedForAgainUntilTheBoardsItHoldsChange() async throws {
        let core = PagedCore()
        core.refuseOpen(.task("CC-14"), with: CoreError(code: .invalidParams, message: "params.place.id is not a plain path segment."))
        core.refuseOpen(.plan("P-1"), with: CoreError(code: .unknownBoard, message: "This core holds no key for pow/cc-app."))
        let poller = BoardViewPoller(core: core, interval: .milliseconds(20))
        let log = ChangeLog(poller)
        func states() -> [String] {
            log.all.compactMap { change in
                if case .page(let view, _) = change { return "\(view.place) \(view.state.rawValue) \(view.message ?? "-")" }
                return nil
            }
        }
        func opens(_ place: String) -> Int {
            core.calls.filter { $0.hasPrefix("\(PageOpen.name) \(place)") }.count
        }
        func rounds(_ more: Int) async throws {
            let start = core.calls.filter { $0.hasPrefix(BoardView.name) }.count
            try await log.waitForChanges(within: .seconds(5)) { _ in
                core.calls.filter { $0.hasPrefix(BoardView.name) }.count >= start + more
            }
        }
        await poller.windowOpened()
        // An id no board can hold: the task the board does not have, said once.
        await poller.show(pages: [task])
        try await waitFor(log, pages: 1)
        #expect(states() == [#"task("CC-14") not_found -"#])
        try await rounds(4)
        #expect(opens(#"task("CC-14")"#) == 1 && log.pages.count == 1, "\(core.calls)")
        // A board the core holds no key for: not paired, in the core's words, said once.
        await poller.show(pages: [task, plan])
        try await waitFor(log, pages: 2)
        #expect(states().last == #"plan("P-1") not_paired This core holds no key for pow/cc-app."#)
        try await rounds(4)
        #expect(opens(#"plan("P-1")"#) == 1 && log.pages.count == 2, "\(core.calls)")
        // The core holds other boards now, as after a pairing: the page is asked for again.
        core.refuseOpen(.plan("P-1"), with: nil)
        core.hold(also: ["pow/commitcycle"])
        try await waitFor(log, pages: 3)
        #expect(states().last == #"plan("P-1") loading -"#)
        #expect(opens(#"plan("P-1")"#) == 2)
        await poller.windowClosed()
    }

    @Test func aRoomThatAskedForMoreRowsOfOneListGetsThemAtEachRoundAndTheOtherListAsItWas() async throws {
        let core = PagedCore()
        let poller = BoardViewPoller(core: core, interval: .milliseconds(20))
        await poller.windowOpened()
        await poller.rows(BoardView.ListRows(inProgress: 60), of: "pow/cc-app")
        let deadline = ContinuousClock.now + .seconds(5)
        while !core.calls.contains("\(BoardView.name) 60/30") {
            try #require(ContinuousClock.now < deadline, "\(core.calls)")
            try await Task.sleep(for: .milliseconds(20))
        }
        await poller.rows(BoardView.ListRows(inProgress: 60, inReview: 90), of: "pow/cc-app")
        while !core.calls.contains("\(BoardView.name) 60/90") {
            try #require(ContinuousClock.now < deadline, "\(core.calls)")
            try await Task.sleep(for: .milliseconds(20))
        }
        await poller.rows(BoardView.ListRows(), of: "pow/cc-app")
        let asked = core.calls.count
        while core.calls.count < asked + 4 {
            try #require(ContinuousClock.now < deadline, "\(core.calls)")
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(core.calls.last { $0.hasPrefix(BoardView.name) } == "\(BoardView.name) 30/30")
        await poller.windowClosed()
    }

    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func thePollReadsAPageThroughTheRealCoreAndTheStubBoardWithGetsOnly() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let board = stub.credential
        let executable = try #require(Fixtures.realCore)
        let supervisor = CoreSupervisor(
            policy: CoreSupervisor.Policy(startTimeout: .seconds(20)), boards: { [board] }, now: { ContinuousClock.now }
        ) { CoreProcess(executable: executable) }
        await supervisor.start()
        let poller = BoardViewPoller(core: supervisor, interval: .milliseconds(200))
        let log = ChangeLog(poller)
        await poller.windowOpened()
        await poller.show(pages: [PageAddress(board: stub.board, place: .task("CC-4"))])
        try await log.waitForChanges(within: .seconds(20)) { changes in
            changes.contains { change in
                if case .page(let view, _) = change { return view.state == .content }
                return false
            }
        }
        let read = log.all.compactMap { change -> PageView.Snapshot? in
            if case .page(let view, _) = change { return view }
            return nil
        }
        #expect(read.last?.task?.title == "The window")
        await poller.windowClosed()
        #expect(try await stub.requests().allSatisfy { $0.method == "GET" })
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
    }
}
