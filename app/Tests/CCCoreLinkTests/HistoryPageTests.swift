import CCBoardView
import Foundation
import Testing
@testable import CCCoreLink

/// The audit trail, a task's whole history and the files' history (CC-33): their places and
/// pages as the core writes them in core/protocol/fixtures/pages/, page.more, and the real
/// core reading each from the stub board on demand.
@Suite struct HistoryPageTests {
    /// The examples of core/protocol/fixtures/pages/, each named for its type and what it shows.
    static let examples: [String] = {
        let folder = ProtocolFiles.fixtures.appendingPathComponent("pages", isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(".json".count)) }
            .sorted()
    }()

    static func example(_ name: String) throws -> Data {
        try Data(contentsOf: ProtocolFiles.fixtures.appendingPathComponent("pages/\(name).json"))
    }

    /// The message type an example is of: its name up to what it shows.
    static func type(of name: String) -> String? {
        CoreMessages.types.keys.filter { name.hasPrefix("\($0).") }.max { $0.count < $1.count }
    }

    @Test func theExamplesCoverEveryNewPlaceAndPage() {
        #expect(Self.examples.count >= 9, "\(Self.examples)")
        for name in [
            "page.open.request.audit", "page.open.request.files", "page.open.request.file", "page.view.result.audit",
            "page.view.result.files", "page.view.result.file", "page.view.result.task-done", "page.more.request.audits",
            "page.more.result.full",
        ] {
            #expect(Self.examples.contains(name), "\(name)")
        }
    }

    @Test(arguments: examples)
    func eachExampleDecodesAndEncodesAgainToTheSameJSON(_ name: String) throws {
        let type = try #require(Self.type(of: name), "\(name) names no message type")
        let decode = try #require(CoreMessages.types[type])
        let example = try Self.example(name)
        let again = try decode(example)
        #expect(try ProtocolFiles.canonical(again) == ProtocolFiles.canonical(example), "\(name)")
    }

    @Test func theExamplesReadAsTheirTypes() throws {
        let open = try CoreMessages.decode(CoreRequest<PageOpen>.self, from: Self.example("page.open.request.audit"))
        #expect(
            open.params?.place
                == .audit(
                    PageView.AuditQuery(
                        q: "reader", eventKind: .block, notable: true, sort: .recent, cursor: "WzIsNCwiMjAyNi0xMi0xMVQxODowMDowMC4wMDBaIiwiQ0MtMTIiXQ")))
        let audit = try #require(try CoreMessages.result(of: PageView.self, from: Self.example("page.view.result.audit")).view?.audit)
        #expect(audit.totals[.block] == audit.totals.block)
        #expect(!audit.rows.rows.isEmpty)
        let files = try #require(try CoreMessages.result(of: PageView.self, from: Self.example("page.view.result.files")).view?.recentFiles)
        #expect(!files.rows.rows.isEmpty)
        let file = try #require(try CoreMessages.result(of: PageView.self, from: Self.example("page.view.result.file")).view?.file)
        #expect(file.folder && file.path == "core/src/board/")
        #expect(file.tasks.rows.map(\.source) == [.reported, .git])
        #expect(file.tasks.rows.last?.title == nil)
        let done = try #require(try CoreMessages.result(of: PageView.self, from: Self.example("page.view.result.task-done")).view?.task)
        #expect(done.state == "Done" && done.history.reading == true)
        #expect(done.audits?.rows.count == 1)
        let more = try CoreMessages.decode(CoreRequest<PageMore>.self, from: Self.example("page.more.request.audits"))
        #expect(more.params == PageMore.Params(page: "page-7", part: .audits))
        #expect(open.params?.board == "pow/cc-app")
        #expect(try CoreMessages.result(of: PageMore.self, from: Self.example("page.more.result.full")).outcome == .full)
    }

    @Test(arguments: [
        (PageView.Place.audit(PageView.AuditQuery()), #"{"kind":"audit"}"#),
        (.audit(PageView.AuditQuery(q: "drawer", notable: true)), #"{"kind":"audit","notable":true,"q":"drawer"}"#),
        (.files(cursor: nil), #"{"kind":"files"}"#),
        (.files(cursor: "WzFd"), #"{"cursor":"WzFd","kind":"files"}"#),
        (.file("core/src/"), #"{"kind":"file","path":"core/src/"}"#),
    ])
    func aPlaceOfCC33EncodesAsTheCoreReadsIt(_ place: PageView.Place, _ json: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        #expect(String(decoding: try encoder.encode(place), as: UTF8.self) == json)
        #expect(try JSONDecoder().decode(PageView.Place.self, from: Data(json.utf8)) == place)
    }

    @Test func pageMoreAsksForTheHistoryUnlessTold() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        #expect(String(decoding: try encoder.encode(PageMore.Params(page: "page-3")), as: UTF8.self) == #"{"page":"page-3"}"#)
        #expect(PageMore.name == "page.more")
        #expect(CoreMessages.methods.contains { $0.name == PageMore.name })
    }

    @Test func aTaskPageWithoutTheNewFieldsReadsAsBefore() throws {
        let result = try CoreMessages.result(of: PageView.self, from: ProtocolFiles.fixture("page.view.result"))
        let task = try #require(result.view?.task)
        #expect(task.audits == nil && task.auditsReading == nil && task.cut == nil)
        #expect(task.history.newer == nil && task.history.reading == nil)
        // CC-73: nor the repository, the overlaps, or a pull request's link.
        #expect(task.repo == nil && task.overlaps == nil && task.prs.rows.allSatisfy { $0.linked == nil } && task.files.from == nil)
    }
}

/// The real core reads the audit trail, the recent files, a file's history and a Done
/// task's audit record from the stub board, each on demand and with GETs only.
@Suite(.serialized) struct HistoryReaderTests {
    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func theRealCoreReadsTheThreeHistoriesAndAnAuditRecordOnDemand() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let board = stub.credential
        let executable = try #require(Fixtures.realCore)
        let supervisor = CoreSupervisor(
            policy: CoreSupervisor.Policy(startTimeout: .seconds(20)), boards: { [board] }, now: { ContinuousClock.now }
        ) { CoreProcess(executable: executable) }
        await supervisor.start()
        #expect(try await supervisor.readerVisible(true) == true)
        let pages = PageReaderTests()

        let audit = try await supervisor.openPage(.audit(PageView.AuditQuery()), on: stub.board)
        let trail = try #require(try await pages.waitForPage(supervisor, audit) { $0.state == .content }.audit)
        #expect(trail.rows.rows.map(\.id) == ["CC-4"])
        #expect(trail.count == 1 && trail.next == nil)

        let recent = try await supervisor.openPage(.files(cursor: nil), on: stub.board)
        let files = try #require(try await pages.waitForPage(supervisor, recent) { $0.state == .content }.recentFiles)
        #expect(files.rows.rows.map(\.path) == ["app/Sources/Studio.swift"])
        #expect(files.rows.rows.first?.taskId == "CC-4")

        let one = try await supervisor.openPage(.file("app/Sources/Studio.swift"), on: stub.board)
        let file = try #require(try await pages.waitForPage(supervisor, one) { $0.state == .content }.file)
        #expect(!file.folder && file.tasks.rows.map(\.taskId) == ["CC-4"])

        // A Done task's record is read only once asked for, and once.
        let done = try await supervisor.openPage(.task("CC-1"), on: stub.board)
        let before = try #require(try await pages.waitForPage(supervisor, done) { $0.state == .content }.task)
        #expect(before.state == "Done" && before.audits == nil)
        #expect(try await supervisor.morePage(done, part: .audits) == .reading)
        let read = try await pages.waitForPage(supervisor, done) { $0.task?.audits != nil }
        #expect(read.task?.audits?.rows.first?.text.contains("# CC-1 — audit record") == true)
        #expect(read.task?.auditsReading == nil)
        #expect(try await supervisor.morePage(done, part: .audits) == .full)
        // CC-1 has no events older than its newest page; the audit trail's page is no task's.
        #expect(try await supervisor.morePage(done) == .none)
        #expect(try await supervisor.morePage(audit, part: .audits) == .none)
        #expect(try await supervisor.morePage(audit) == .none)

        await #expect(throws: CoreProcess.Failure.self) { try await supervisor.morePage("page-999") }
        let requests = try await stub.requests()
        #expect(requests.allSatisfy { $0.method == "GET" })
        #expect(requests.filter { $0.path.hasSuffix("tasks/CC-1/audit") }.count == 1, "\(requests.map(\.path))")
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
    }
}
