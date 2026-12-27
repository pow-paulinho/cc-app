import CCSessions
import Foundation
import Testing

/// worktree.find's, cycle.run's and cycle.wait's messages as the core writes them (CC-62, CC-83):
/// the ones at the top of the fixtures and those in each method's folder decode to the same JSON,
/// each status carries what it says, and the app knows every reason, move and status the core
/// gives.
@Suite struct CycleRunTests {
    struct Answer<Result: Codable & Equatable>: Codable, Equatable {
        var id: Int
        var result: Result
    }

    struct Request<Params: Codable & Equatable>: Codable, Equatable {
        var id: Int
        var method: String
        var params: Params
        var timeoutMs: Int

        enum CodingKeys: String, CodingKey {
            case id, method, params
            case timeoutMs = "timeout_ms"
        }
    }

    /// A method's fixtures of one kind, `result` or `request`: the one at the top, and its folder's.
    static func fixtures(_ method: String, _ kind: String) throws -> [String] {
        let folder = try FileManager.default.contentsOfDirectory(atPath: CoreFiles.fixtures.appendingPathComponent(method).path)
            .filter { $0.hasSuffix(".\(kind).json") }
            .map { "\(method)/\($0)" }
        return (["\(method).\(kind).json"] + folder).sorted()
    }

    static func roundTrip<Value: Codable & Equatable>(_ type: Value.Type, _ name: String) throws -> Value {
        let fixture = try CoreFiles.fixture(name)
        let value = try JSONDecoder().decode(type, from: fixture)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(try CoreFiles.canonical(try encoder.encode(value)) == CoreFiles.canonical(fixture), "\(name)")
        return value
    }

    @Test(arguments: try fixtures("worktree.find", "result"))
    func eachWorktreeAnswerDecodesAgainToTheSameJSONAndCarriesWhatItSays(_ name: String) throws {
        let result = try Self.roundTrip(Answer<WorktreeFind.Result>.self, name).result
        switch result.status {
        case .found: #expect(result.worktree != nil && result.reason == nil && result.message == nil, "\(name)")
        case .notFound: #expect(result.reason != nil && result.message == nil, "\(name)")
        case .failed: #expect(result.message != nil && result.reason == nil && result.worktree == nil, "\(name)")
        }
        #expect((result.names != nil) == (result.reason == .otherBoard), "\(name)")
        let listed: Set<WorktreeFind.Miss> = [.gone, .noBoard, .otherBoard]
        #expect((result.worktree != nil) == (result.status == .found || listed.contains(result.reason ?? .noWorktree)), "\(name)")
    }

    @Test func theWorktreeFixturesHoldEveryReasonTheCoreGives() throws {
        let reasons = try Self.fixtures("worktree.find", "result").compactMap { name in
            try JSONDecoder().decode(Answer<WorktreeFind.Result>.self, from: CoreFiles.fixture(name)).result.reason
        }
        #expect(Set(reasons) == Set(WorktreeFind.Miss.allCases))
        #expect(WorktreeFind.Miss.allCases.map(\.rawValue) == (try CoreFiles.coreList("WORKTREE_MISSES")))
        #expect(CycleRun.Action.allCases.map(\.rawValue) == (try CoreFiles.coreList("CYCLE_ACTIONS")))
    }

    @Test(arguments: try fixtures("cycle.run", "request"))
    func eachRunDecodesAgainToTheSameJSON(_ name: String) throws {
        let params = try Self.roundTrip(Request<CycleRun.Params>.self, name).params
        switch params.action {
        case .close: #expect(params.fields.evidence != nil && params.fields.reason == nil && params.fields.note == nil, "\(name)")
        case .sendBack:
            #expect(params.fields.reason != nil && params.fields.evidence == nil && params.fields.override == nil && params.fields.note == nil, "\(name)")
        case .handIn:
            #expect(params.fields.note != nil && params.fields.reason == nil && params.fields.evidence == nil && params.fields.override == nil, "\(name)")
        }
    }

    @Test func theRunFixturesHoldEveryMoveTheCoreRunsAndAHandInsNoteWhole() throws {
        let actions = try Self.fixtures("cycle.run", "request").map { name in
            try JSONDecoder().decode(Request<CycleRun.Params>.self, from: CoreFiles.fixture(name)).params.action
        }
        #expect(Set(actions) == Set(CycleRun.Action.allCases))
        // CC-83: the note, its lines and all, as the one value of `note`.
        let handIn = try Self.roundTrip(Request<CycleRun.Params>.self, "cycle.run/hand-in.request.json").params
        #expect(handIn.action == .handIn)
        #expect(handIn.fields == .handIn(
            task: "CC-14",
            note: "## Done\nThe room, its rows and its notices.\n## Verification\nswift test on Linux: 107 tests pass.\n## Criteria\n1. Met: RenderScreens draws 14 states."))
    }

    @Test func theLookAndTheWaitAskAsTheCoreTakesThem() throws {
        let look = try Self.roundTrip(Request<WorktreeFind.Params>.self, "worktree.find.request.json")
        #expect(look.method == "worktree.find")
        #expect(look.params == WorktreeFind.Params(board: "pow/cc-app", checkout: "/Users/someone/code/cc-app", branch: "task/CC-14-the-studio-window"))
        let wait = try Self.roundTrip(Request<CycleWait.Params>.self, "cycle.wait.request.json")
        #expect(wait.method == "cycle.wait" && wait.params == CycleWait.Params(run: "3f2c9a8e-5b1d-4c7a-9e60-2d8b7f41a0c3"))
    }

    @Test(arguments: try fixtures("cycle.run", "result"))
    func eachRunAnswerSaysWhetherCycleWasSetGoing(_ name: String) throws {
        let result = try Self.roundTrip(Answer<CycleRun.Result>.self, name).result
        switch result.status {
        case .running: #expect(result.run != nil && result.message == nil && result.ran == nil, "\(name)")
        case .failed: #expect(result.run == nil && result.message != nil && result.ran == false, "\(name)")
        }
    }

    @Test(arguments: try fixtures("cycle.wait", "result"))
    func eachEndDecodesAgainToTheSameJSONAndCarriesWhatItSays(_ name: String) throws {
        let result = try Self.roundTrip(Answer<CycleWait.Result>.self, name).result
        switch result.status {
        case .done: #expect(result.stdout != nil && result.stderr != nil && result.exit == nil && result.message == nil, "\(name)")
        case .refused: #expect(result.stdout != nil && result.stderr != nil && result.exit != nil && result.message == nil, "\(name)")
        case .failed: #expect(result.message != nil && result.ran != nil && result.exit == nil, "\(name)")
        case .unknown: #expect(result.board == nil && result.task == nil && result.stdout == nil, "\(name)")
        }
        #expect((result.board != nil) == (result.status != .unknown), "\(name)")
    }

    @Test func theEndFixturesHoldEveryStatusTheCoreGives() throws {
        let statuses = try Self.fixtures("cycle.wait", "result").map { name in
            try JSONDecoder().decode(Answer<CycleWait.Result>.self, from: CoreFiles.fixture(name)).result.status
        }
        #expect(Set(statuses) == Set(CycleWait.Status.allCases))
        let runs = try Self.fixtures("cycle.run", "result").map { name in
            try JSONDecoder().decode(Answer<CycleRun.Result>.self, from: CoreFiles.fixture(name)).result.status
        }
        #expect(Set(runs) == Set(CycleRun.Status.allCases))
    }

    @Test func aReasonOrAStatusThisAppDoesNotKnowFailsTheAnswer() throws {
        let worktree = #"{"id":1,"result":{"board":"pow/cc-app","checkout":"/x","branch":"task/CC-1","status":"not_found","reason":"far"}}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Answer<WorktreeFind.Result>.self, from: Data(worktree.utf8)) }
        let end = #"{"id":1,"result":{"run":"r","status":"paused"}}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Answer<CycleWait.Result>.self, from: Data(end.utf8)) }
    }
}
