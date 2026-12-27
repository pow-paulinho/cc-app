import CCBoardView
import CCCoreLink
import CCFixtures
import CCStudioModel
import Foundation
import Testing
@testable import CCPairing

/// The guided setup's reads (CC-82): once a connector is made for a client, the machines list
/// until the board saw it call, then what the setup wrote until the map holds a zone, only while
/// the Studio's window is open and for GuidedSetup.limit at most each step; and what the setup
/// wrote, each time the Machines page shows its lists. A stand-in core answers, and notes each
/// question.
@MainActor
@Suite(.serialized) struct SetupLinkTests {
    static let board = AdminFixtures.board

    /// A core that answers admin.read of the machines and setup.read from what it was given, the
    /// last answer again once the rest were given, and notes each question and when it came.
    final class SetupCore: CoreCalling, @unchecked Sendable {
        enum Asked: Equatable {
            case machines(String)
            case setup(String)
        }

        private let lock = NSLock()
        private var machines: [Result<AdminRead.Answer, CoreSupervisor.Failure>]
        private var setups: [SetupRead.Answer]
        private var asked: [(question: Asked, at: ContinuousClock.Instant)] = []

        init(machines: [Result<AdminRead.Answer, CoreSupervisor.Failure>], setups: [SetupRead.Answer]) {
            self.machines = machines
            self.setups = setups
        }

        /// Each question, in the order it came.
        var questions: [Asked] { lock.withLock { asked.map(\.question) } }
        /// When the first question of the machines came.
        var firstMachinesAt: ContinuousClock.Instant? {
            lock.withLock { asked.first { if case .machines = $0.question { true } else { false } }?.at }
        }

        func call<Method: CoreMethod>(_ method: Method.Type, _ params: Method.Params?, timeout: Duration) async throws -> Method.Result {
            if let params = params as? AdminRead.Params {
                #expect(params.list == .machines)
                let answer = lock.withLock {
                    asked.append((.machines(params.board), .now))
                    return machines.count > 1 ? machines.removeFirst() : machines[0]
                }
                return try #require(try answer.get() as? Method.Result)
            }
            if let params = params as? SetupRead.Params {
                let answer = lock.withLock {
                    asked.append((.setup(params.board), .now))
                    return setups.count > 1 ? setups.removeFirst() : setups[0]
                }
                return try #require(answer as? Method.Result)
            }
            throw CoreSupervisor.Failure.notReady
        }
    }

    /// The time the model reads, which a test moves on.
    final class Clock {
        var now = StudioFixtures.now
    }

    static let fast = SetupLink.Intervals(machines: .milliseconds(40), setup: .milliseconds(40), tick: .milliseconds(5))

    static func machines(called: Bool) -> Result<AdminRead.Answer, CoreSupervisor.Failure> {
        .success(AdminFixtures.machinesWithConnector(called: called))
    }

    /// A model on the Machines page, signed in, with a connector made for Claude Code and its
    /// wait for the call, fed to `link`.
    func waiting(_ link: SetupLink, clock: Clock = Clock(), state: StudioState = AdminFixtures.machinesSetup(.waiting)) -> StudioModel {
        let model = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system), actions: .none,
            state: state, clock: { clock.now })
        link.feed(model)
        return model
    }

    // MARK: - The wait

    @Test func whileTheWindowIsOpenTheWaitReadsTheMachinesUntilTheCallThenTheSetupUntilItRan() async throws {
        let core = SetupCore(
            machines: [Self.machines(called: false), Self.machines(called: true)],
            setups: [AdminFixtures.setupEmpty, AdminFixtures.setupEmpty, AdminFixtures.setupWrote])
        let link = SetupLink(core: core, intervals: Self.fast)
        let model = waiting(link)
        let board = Self.board.description
        // The page shows its lists: what the setup wrote is read once, and nothing more while the
        // window is not open. A fixed wait, for nothing to happen in it.
        await link.readsDone()
        try await Task.sleep(for: .milliseconds(150))
        #expect(core.questions == [.setup(board)])
        #expect(!link.isPolling)

        let opened = ContinuousClock.now
        await link.events.opened()
        let calledAt = AdminFixtures.setupMachineCalled.lastSeenAt ?? ""
        try await until { model.state.admin[Self.board]?.setup?.step == .setup(calledAt: calledAt) }
        // The first read came one interval after the window opened, not at once.
        let first = try #require(core.firstMachinesAt)
        #expect(first - opened >= Self.fast.machines)
        try await until { model.state.admin[Self.board]?.setup?.step == .done(calledAt: calledAt) }
        try await until { !link.isPolling }
        #expect(model.state.admin[Self.board]?.wrote == AdminFixtures.setupWrote)

        // The machines until the call, then what the setup wrote, and nothing once it ran.
        let questions = core.questions
        #expect(questions.prefix(3) == [.setup(board), .machines(board), .machines(board)])
        #expect(questions.dropFirst(3).allSatisfy { $0 == .setup(board) } && questions.count >= 5)
        try await Task.sleep(for: .milliseconds(150))
        #expect(core.questions.count == questions.count)
    }

    @Test func theWindowClosingStopsTheWaitWhichSaysSoAndWaitsAgainWhenAsked() async throws {
        let core = SetupCore(machines: [Self.machines(called: false)], setups: [AdminFixtures.setupEmpty])
        let link = SetupLink(core: core, intervals: Self.fast)
        let model = waiting(link)
        await link.events.opened()
        try await until { core.questions.filter { $0 == .machines(Self.board.description) }.count >= 2 }

        await link.events.closed()
        #expect(model.state.admin[Self.board]?.setup?.stopped == .windowClosed && !link.isPolling)
        let asked = core.questions.count
        // A fixed wait, for nothing to happen in it: nothing is read once the window closed, nor
        // when it opens again, until someone asks.
        try await Task.sleep(for: .milliseconds(150))
        await link.events.opened()
        try await Task.sleep(for: .milliseconds(150))
        #expect(core.questions.count == asked && !link.isPolling)
        #expect(model.state.admin[Self.board]?.setup?.stopped == .windowClosed)

        // ⌘R or Wait again: it reads again.
        model.asked(Self.board)
        #expect(model.state.admin[Self.board]?.setup?.stopped == nil)
        try await until { core.questions.filter { $0 == .machines(Self.board.description) }.count >= 3 }
        #expect(link.isPolling)
        await link.events.closed()
    }

    @Test func theWaitStopsAtItsLimitByTheModelsClockAndSaysSo() async throws {
        let core = SetupCore(machines: [Self.machines(called: false)], setups: [AdminFixtures.setupEmpty])
        let link = SetupLink(core: core, intervals: Self.fast)
        let clock = Clock()
        let model = waiting(link, clock: clock)
        await link.events.opened()
        try await until { core.questions.contains(.machines(Self.board.description)) }

        clock.now = clock.now.addingTimeInterval(GuidedSetup.limit)
        try await until { model.state.admin[Self.board]?.setup?.stopped == .limit }
        try await until { !link.isPolling }
        let asked = core.questions.count
        // A fixed wait, for nothing to happen in it.
        try await Task.sleep(for: .milliseconds(150))
        #expect(core.questions.count == asked)
        await link.events.closed()
        // The window's close says nothing more of a wait that stopped already.
        #expect(model.state.admin[Self.board]?.setup?.stopped == .limit)
    }

    @Test func aReadThatFailsIsSaidOnTheWaitAloneAndTheNextIsTried() async throws {
        let core = SetupCore(
            machines: [.failure(.failed("the core quit")), Self.machines(called: true)], setups: [AdminFixtures.setupEmpty])
        let link = SetupLink(core: core, intervals: SetupLink.Intervals(machines: .milliseconds(150), setup: .seconds(60), tick: .milliseconds(5)))
        let model = waiting(link)
        let list = model.state.admin[Self.board]?.machines
        await link.events.opened()
        try await until { model.state.admin[Self.board]?.setup?.trouble != nil }
        #expect(model.state.admin[Self.board]?.setup?.trouble?.hasSuffix("Nothing was read.") == true)
        // The page's list stays as it was read.
        #expect(model.state.admin[Self.board]?.machines == list)
        let calledAt = AdminFixtures.setupMachineCalled.lastSeenAt ?? ""
        try await until { model.state.admin[Self.board]?.setup?.step == .setup(calledAt: calledAt) }
        #expect(model.state.admin[Self.board]?.setup?.trouble == nil)
        await link.events.closed()
    }

    // MARK: - What the setup wrote, for the page

    @Test func thePageReadsWhatTheSetupWroteEachTimeItShowsItsListsSignedIn() async throws {
        let core = SetupCore(machines: [Self.machines(called: false)], setups: [AdminFixtures.setupEmpty, AdminFixtures.setupWrote])
        let link = SetupLink(core: core, intervals: Self.fast)
        let model = waiting(link, state: AdminFixtures.machinesSetup(.connect))
        let board = Self.board.description
        await link.readsDone()
        #expect(core.questions == [.setup(board)] && model.state.admin[Self.board]?.wrote == AdminFixtures.setupEmpty)
        // ⌘R reads the lists again, and what the setup wrote with them.
        model.asked(Self.board)
        await link.readsDone()
        #expect(core.questions == [.setup(board), .setup(board)] && model.state.admin[Self.board]?.wrote == AdminFixtures.setupWrote)
        // Signed out, the page shows none of it, and nothing is read.
        model.signedIn(nil)
        model.asked(Self.board)
        await link.readsDone()
        #expect(core.questions.count == 2)
        // No wait was started: the window opening reads nothing either.
        await link.events.opened()
        try await Task.sleep(for: .milliseconds(100))
        #expect(core.questions.count == 2 && !link.isPolling)
        await link.events.closed()
    }

    // MARK: - The sources

    /// Nothing of the guided setup logs, keeps a default or writes a file: the connector the sheet
    /// shows once reaches none of them, and the machine id the wait keeps is held in memory only.
    @Test func theGuidedSetupLogsNothingKeepsNoDefaultAndWritesNoFile() throws {
        let files: Set<String> = [
            "CCBoardView/SetupRead.swift", "CCCoreLink/SetupRead.swift", "CCPairing/SetupLink.swift", "CCStudioModel/Admin/GuidedSetup.swift",
            "CCStudioModel/Admin/GuidedSetupPresenter.swift", "CCStudioModel/Admin/SetupClient.swift", "CCStudioModel/Decisions/AdminSheet.swift",
            "CCStudioModel/Decisions/AdminChange.swift", "CCForMacUI/Studio/StudioSetupBlocks.swift",
        ]
        let sources = Set(try OnlyTheConfirmationWritesTests.files().map(\.path))
        #expect(files.isSubset(of: sources))
        let patterns = [
            #"(^|[^A-Za-z0-9_])Logger\b"#, #"(^|[^A-Za-z0-9_.])print\s*\("#, #"(^|[^A-Za-z0-9_])NSLog\s*\("#, #"(^|[^A-Za-z0-9_])os_log\s*\("#,
            #"(^|[^A-Za-z0-9_])dump\s*\("#, #"UserDefaults"#, #"@AppStorage"#, #"FileManager"#, #"FileHandle"#, #"\.write\s*\(\s*to:"#,
            #"(^|[^A-Za-z0-9_])fopen\s*\("#,
        ]
        for pattern in patterns {
            let naming = Set(try OnlyTheConfirmationWritesTests.naming(pattern))
            #expect(files.isDisjoint(with: naming), "\(pattern): \(files.intersection(naming).sorted())")
        }
    }

    @Test func withoutACoreNothingIsReadAndTheWaitStillStopsWithTheWindow() async {
        let link = SetupLink(core: nil, intervals: Self.fast)
        let model = waiting(link)
        await link.events.opened()
        #expect(!link.isPolling)
        await link.events.closed()
        #expect(model.state.admin[Self.board]?.setup?.stopped == .windowClosed)
    }
}
