import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// This Mac's agent sessions in the Studio (CC-57): the poll hands the model each new view with
/// the claude the app found or the person chose; the programs are found in the usual install
/// places with a stat, and a file chosen in their place is taken only when it is that program;
/// a board's checkout is taken only once the core said it is the top folder of a checkout whose
/// `.zones/board.json` names the board, and is kept in the app's defaults under `checkouts`.
/// With the window closed, the poll asks every 5 seconds naming no claude while the app wants
/// it, and not at all otherwise (CC-67).
@MainActor @Suite struct SessionsLinkTests {
    static let ccApp = BoardName(tenant: "pow", repo: "cc-app")!
    static let commitcycle = BoardName(tenant: "pow", repo: "commitcycle")!

    /// A core that answers sessions.view with the view it holds and checkout.check as told, and
    /// notes the claude each sessions.view named, and when it came (CC-67); told to, it holds its
    /// sessions.view answers until released (CC-64).
    final class SessionsCore: CoreCalling, @unchecked Sendable {
        private let lock = NSLock()
        private var view: SessionsView.Snapshot
        private var revision = 1
        private var claudes: [String?] = []
        private var times: [ContinuousClock.Instant] = []
        private var checks: [CheckoutCheck.Params] = []
        private var holding = false
        private var held: [CheckedContinuation<Void, Never>] = []
        var answer: @Sendable (CheckoutCheck.Params) throws -> CheckoutCheck.Result

        init(
            view: SessionsView.Snapshot,
            answer: @escaping @Sendable (CheckoutCheck.Params) throws -> CheckoutCheck.Result = {
                CheckoutCheck.Result(board: $0.board, path: $0.path, status: .ok, checkout: $0.path)
            }
        ) {
            self.view = view
            self.answer = answer
        }

        /// The view from now on, at a new revision.
        func show(_ view: SessionsView.Snapshot) {
            lock.withLock {
                self.view = view
                revision += 1
            }
        }

        var named: [String?] { lock.withLock { claudes } }
        /// When each sessions.view came, in order (CC-67).
        var asked: [ContinuousClock.Instant] { lock.withLock { times } }
        var checked: [CheckoutCheck.Params] { lock.withLock { checks } }

        /// From now on, each sessions.view answer waits until ``release()`` (CC-64).
        func hold() {
            lock.withLock { holding = true }
        }

        /// The answers held go, and the next go at once.
        func release() {
            let waiting: [CheckedContinuation<Void, Never>] = lock.withLock {
                holding = false
                let waiting = held
                held = []
                return waiting
            }
            for continuation in waiting { continuation.resume() }
        }

        func call<Method: CoreMethod>(_ method: Method.Type, _ params: Method.Params?, timeout: Duration) async throws -> Method.Result {
            if let params = params as? SessionsView.Params {
                let waits: Bool = lock.withLock {
                    claudes.append(params.claude)
                    times.append(.now)
                    return holding
                }
                if waits {
                    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                        let now: Bool = lock.withLock {
                            guard holding else { return true }
                            held.append(continuation)
                            return false
                        }
                        if now { continuation.resume() }
                    }
                }
                let result: SessionsView.Result = lock.withLock {
                    let current = "r\(revision)"
                    return params.revision == current
                        ? SessionsView.Result(revision: current, unchanged: true) : SessionsView.Result(revision: current, view: view)
                }
                return try #require(result as? Method.Result)
            }
            if let params = params as? CheckoutCheck.Params {
                lock.withLock { checks.append(params) }
                return try #require(try answer(params) as? Method.Result)
            }
            throw CoreSupervisor.Failure.notReady
        }
    }

    /// Files as a fake Mac holds them: the paths of programs this Mac user can run, and of files that are not.
    static func files(programs: Set<String>, notRunnable: Set<String> = [], folders: Set<String> = []) -> ProgramFiles {
        ProgramFiles { path in
            if programs.contains(path) { return nil }
            if notRunnable.contains(path) { return .notRunnable }
            if folders.contains(path) { return .notAFile }
            return .notThere
        }
    }

    func model(_ link: SessionsLink, state: StudioState = StudioState(paired: [ccApp], core: .running(version: "0.1.0"))) -> StudioModel {
        let model = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
            actions: StudioActions(open: { _ in }, readAgain: { _ in }, showPairing: {}, setAppearance: { _ in }, choose: { link.choose($0) }),
            state: state)
        link.feed(model)
        return model
    }

    // MARK: - The programs

    @Test func claudeAndCycleAreFoundInTheFirstUsualPlaceThatHoldsThemAndNowhereElse() {
        let home = "/Users/someone"
        let files = Self.files(
            programs: ["/Users/someone/.bun/bin/claude", "/usr/local/bin/claude", "/opt/homebrew/bin/cycle"],
            notRunnable: ["/Users/someone/.local/bin/claude"], folders: ["/Users/someone/.claude/local/claude"])
        // Not the one that does not run, nor the folder, and before bun's.
        #expect(files.find(.claude, home: home) == .found("/usr/local/bin/claude"))
        #expect(files.find(.cycle, home: home) == .found("/opt/homebrew/bin/cycle"))
        // CC-65: codex in the same places, in the same order, and by its own name alone.
        let codex = Self.files(programs: ["/usr/local/bin/codex", "/Users/someone/.bun/bin/codex", "/opt/homebrew/bin/claude"])
        #expect(codex.find(.codex, home: home) == .found("/usr/local/bin/codex"))
        #expect(codex.find(.claude, home: home) == .found("/opt/homebrew/bin/claude"))
        #expect(Self.files(programs: ["/opt/homebrew/bin/codex-aarch64-apple-darwin"]).find(.codex, home: home) == .notFound(searched: MacProgram.usualPlaces(home: home)))
        #expect(
            Self.files(programs: []).find(.cycle, home: "/Users/someone/")
                == .notFound(searched: [
                    "/Users/someone/.local/bin", "/Users/someone/.claude/local", "/opt/homebrew/bin", "/usr/local/bin", "/Users/someone/.bun/bin",
                ]))
    }

    @Test func aStatTellsAProgramAndNothingRunsIt() throws {
        let folder = try Fixtures.directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        // A program that would leave a mark if it ran.
        let mark = folder.appendingPathComponent("ran")
        let claude = folder.appendingPathComponent("claude")
        try Data("#!/bin/sh\ntouch '\(mark.path)'\n".utf8).write(to: claude)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        let text = folder.appendingPathComponent("plain/claude")
        try FileManager.default.createDirectory(at: text.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not a program\n".utf8).write(to: text)
        let folderNamedClaude = folder.appendingPathComponent("dir/claude")
        try FileManager.default.createDirectory(at: folderNamedClaude, withIntermediateDirectories: true)
        let linked = folder.appendingPathComponent("linked/claude")
        try FileManager.default.createDirectory(at: linked.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: claude)
        let broken = folder.appendingPathComponent("broken/claude")
        try FileManager.default.createDirectory(at: broken.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: broken.path, withDestinationPath: folder.appendingPathComponent("gone").path)

        let files = ProgramFiles.system
        #expect(files.check(.claude, path: claude.path) == nil)
        #expect(files.check(.claude, path: linked.path) == nil)
        #expect(files.check(.claude, path: text.path) == .notRunnable)
        #expect(files.check(.claude, path: folderNamedClaude.path) == .notAFile)
        #expect(files.check(.claude, path: broken.path) == .notThere)
        #expect(files.check(.claude, path: folder.appendingPathComponent("nothing/claude").path) == .notThere)
        #expect(files.check(.cycle, path: claude.path) == .otherName)
        #expect(files.check(.claude, path: "claude") == .notThere)
        // A home whose ~/.local/bin holds claude: found there, first.
        let bin = folder.appendingPathComponent("home/.local/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: bin.appendingPathComponent("claude"), withDestinationURL: claude)
        #expect(files.find(.claude, home: folder.appendingPathComponent("home").path) == .found(bin.appendingPathComponent("claude").path))
        #expect(!FileManager.default.fileExists(atPath: mark.path))
    }

    @Test func aProgramChosenIsTakenOnlyWhenItIsThatProgramAndTheChoiceIsKept() async throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let core = SessionsCore(view: SessionsView.Snapshot(
            sessions: SessionsView.Sessions(rows: []), herdr: SessionsView.Herdr(status: .running, terminals: 0),
            hooks: SessionsView.Hooks(status: .listening), agents: SessionsView.Agents(status: .off)))
        let files = Self.files(programs: [
            "/Users/someone/.local/bin/claude", "/Users/someone/tools/claude", "/Users/someone/tools/cycle", "/Users/someone/tools/codex",
        ])
        let link = SessionsLink(core: core, store: MacSetupStore(defaults: defaults), files: files, home: "/Users/someone", interval: .seconds(60))
        let model = model(link)
        #expect(model.state.mac.programs[.claude] == .found("/Users/someone/.local/bin/claude"))
        #expect(model.state.mac.programs[.cycle] == .notFound(searched: MacProgram.usualPlaces(home: "/Users/someone")))

        await link.choose(.program(.cycle), path: "/Users/someone/tools/cycle.tar.gz")
        #expect(model.state.mac.refusals[.program(.cycle)] == .program(.cycle, path: "/Users/someone/tools/cycle.tar.gz", .otherName))
        #expect(defaults.object(forKey: AppDefaults.cyclePath) == nil)
        await link.choose(.program(.claude), path: "/Users/someone/Downloads/claude")
        #expect(model.state.mac.refusals[.program(.claude)] == .program(.claude, path: "/Users/someone/Downloads/claude", .notThere))
        #expect(model.state.mac.programs[.claude] == .found("/Users/someone/.local/bin/claude"))

        await link.choose(.program(.cycle), path: "/Users/someone/tools/cycle")
        await link.choose(.program(.claude), path: "/Users/someone/tools/claude")
        // CC-65: codex, not found in the usual places, is taken from the open panel as they are,
        // only when it is named codex.
        #expect(model.state.mac.programs[.codex] == .notFound(searched: MacProgram.usualPlaces(home: "/Users/someone")))
        await link.choose(.program(.codex), path: "/Users/someone/tools/claude")
        #expect(model.state.mac.refusals[.program(.codex)] == .program(.codex, path: "/Users/someone/tools/claude", .otherName))
        #expect(defaults.object(forKey: AppDefaults.codexPath) == nil)
        await link.choose(.program(.codex), path: "/Users/someone/tools/codex")
        #expect(
            model.state.mac.programs == [
                .claude: .chosen("/Users/someone/tools/claude"), .codex: .chosen("/Users/someone/tools/codex"),
                .cycle: .chosen("/Users/someone/tools/cycle"),
            ])
        #expect(model.state.mac.refusals.isEmpty)
        #expect(defaults.string(forKey: AppDefaults.claudePath) == "/Users/someone/tools/claude")
        #expect(defaults.string(forKey: AppDefaults.cyclePath) == "/Users/someone/tools/cycle")
        #expect(defaults.string(forKey: AppDefaults.codexPath) == "/Users/someone/tools/codex")
        // Kept: a link made again takes them from the defaults.
        let again = SessionsLink(core: nil, store: MacSetupStore(defaults: defaults), files: files, home: "/Users/someone")
        #expect(again.setup.programs[.claude] == .chosen("/Users/someone/tools/claude"))
        #expect(again.setup.programs[.codex] == .chosen("/Users/someone/tools/codex"))
        // Every key written is the app's own.
        #expect(Set((defaults.persistentDomain(forName: suite) ?? [:]).keys).isSubset(of: AppDefaults.owned))
    }

    // MARK: - The sessions

    @Test func whileTheWindowIsOpenThePollHandsTheModelEachNewViewWithTheClaudeTheAppNames() async throws {
        let core = SessionsCore(view: SessionsFixturesForLink.view(terminals: 2))
        let files = Self.files(programs: ["/Users/someone/.local/bin/claude", "/Users/someone/tools/claude"])
        let link = SessionsLink(core: core, store: MacSetupStore(holding: [:]), files: files, home: "/Users/someone", interval: .milliseconds(20))
        let model = model(link)
        #expect(model.state.sessions == nil)
        await link.events.opened()
        try await until { model.state.sessions != nil }
        #expect(model.state.sessions?.herdr.terminals == 2)
        #expect(core.named.allSatisfy { $0 == "/Users/someone/.local/bin/claude" } && !core.named.isEmpty)

        core.show(SessionsFixturesForLink.view(terminals: 3))
        try await until { model.state.sessions?.herdr.terminals == 3 }
        #expect(model.state.sessions?.herdr.terminals == 3)
        // The claude a person chose is named from the next ask on.
        await link.choose(.program(.claude), path: "/Users/someone/tools/claude")
        try await until { core.named.last == "/Users/someone/tools/claude" }
        #expect(core.named.last == "/Users/someone/tools/claude")

        // Closed, the window asks no more: the close ends once the round under way is over (CC-64).
        await link.events.closed()
        let asked = core.named.count
        // A fixed wait, for nothing to happen in it: no round asks once the window has closed.
        try await Task.sleep(for: .milliseconds(100))
        #expect(core.named.count == asked)
    }

    // CC-64: the close does not let a round reach the core after it, as the hosts' poll does not.

    /// The close of the sessions' poll neither waited for a round under way nor stopped one queued
    /// behind it (CC-58). Now a round queued before the close asks nothing after it, and the close
    /// as the window sends it ends once the round under way is over.
    @Test func aRoundUnderWayAsTheWindowClosesSendsNothingToTheCoreAfterTheClose() async throws {
        let core = SessionsCore(view: SessionsFixturesForLink.view(terminals: 2))
        let files = Self.files(programs: ["/Users/someone/.local/bin/claude", "/Users/someone/tools/claude"])
        let link = SessionsLink(core: core, store: MacSetupStore(holding: [:]), files: files, home: "/Users/someone", interval: .seconds(60))
        let model = model(link)
        let poller = try #require(link.poller)
        core.hold()
        await link.events.opened()
        // The first round's question reached the core, which holds its answer.
        try await until { core.named.count == 1 }
        // Another round queues behind it: the person chose another claude, which the poll names at once.
        let choosing = Task { await link.choose(.program(.claude), path: "/Users/someone/tools/claude") }
        // The choice is in the model only once the link has handed it to the poll, before the close
        // below: the poll takes them in that order.
        try await until { model.state.mac.programs[.claude] == .chosen("/Users/someone/tools/claude") }
        // The window closes while the first round is under way; then the core answers it.
        await poller.windowClosed()
        core.release()
        await poller.roundsDone()
        await choosing.value
        #expect(core.named == ["/Users/someone/.local/bin/claude"])
        // The answer to the question asked before the close still reaches the model.
        try await until { model.state.sessions?.herdr.terminals == 2 }

        // Opened again, and closed while a round is under way: the close waits for it.
        core.hold()
        await link.events.opened()
        try await until { core.named.count == 2 }
        let closed = Happened()
        let closing = Task { @MainActor in
            await link.events.closed()
            closed.isSet = true
        }
        // A fixed wait, in which the close must not end: the round under way holds it.
        try await Task.sleep(for: .milliseconds(100))
        #expect(!closed.isSet)
        core.release()
        await closing.value
        #expect(closed.isSet)
        #expect(core.named == ["/Users/someone/.local/bin/claude", "/Users/someone/tools/claude"])
        // A fixed wait, for nothing to happen in it: closed, the window asks no more.
        try await Task.sleep(for: .milliseconds(100))
        #expect(core.named.count == 2)
    }

    // MARK: - CC-67: the poll while the window is closed

    /// With the window closed, the poll asks every 5 seconds naming no claude while the app wants
    /// it, which it does while the Island shows or a paired board's Questions notifications are on
    /// (``QuestionsPoll``), and not at all otherwise; with the window open, it asks as before. The
    /// intervals here are short, the closed one ten times the open one, so that a round of either
    /// tells which poll asked it.
    @Test func withTheWindowClosedThePollAsksNamingNoClaudeOnlyWhileTheIslandShowsOrQuestionsNotify() async throws {
        #expect(SessionsPoller.openInterval == .seconds(2))
        #expect(SessionsPoller.closedInterval == .seconds(5))
        let core = SessionsCore(view: SessionsFixturesForLink.view(terminals: 2))
        let files = Self.files(programs: ["/Users/someone/.local/bin/claude"])
        let closedInterval: Duration = .milliseconds(300)
        let link = SessionsLink(
            core: core, store: MacSetupStore(holding: [:]), files: files, home: "/Users/someone", interval: .milliseconds(30),
            closedInterval: closedInterval)
        let model = model(link)
        let ccApp = Self.ccApp
        let questionsOff = NotificationSettings(off: [ccApp: [.questions]])
        func want(islandShown: Bool, settings: NotificationSettings) async {
            await link.pollWhileClosed(QuestionsPoll.whileClosed(paired: [ccApp], islandShown: islandShown, settings: settings))
        }

        // The Island not shown and Questions off: the window closed asks nothing.
        await want(islandShown: false, settings: questionsOff)
        // A fixed wait, for nothing to happen in it: longer than either interval.
        try await Task.sleep(for: .milliseconds(400))
        #expect(core.named.isEmpty)

        // Questions on: a round at once, naming no claude, then one every closed interval.
        await want(islandShown: false, settings: NotificationSettings())
        try await until { core.named.count >= 3 }
        #expect(core.named.allSatisfy { $0 == nil })
        // The view reaches the model, as the window's does.
        try await until { model.state.sessions?.herdr.terminals == 2 }
        // Each round after the wait of the closed poll, never the open one's.
        let times = core.asked
        for (before, after) in zip(times, times.dropFirst()) {
            #expect(after - before >= closedInterval, "\(after - before)")
        }

        // Off again: nothing more is asked.
        await want(islandShown: false, settings: questionsOff)
        await link.poller?.roundsDone()
        var asked = core.named.count
        try await Task.sleep(for: .milliseconds(400))
        #expect(core.named.count == asked)

        // The Island shows: the closed window's poll again, whatever the settings say.
        await want(islandShown: true, settings: questionsOff)
        try await until { core.named.count >= asked + 2 }
        #expect(core.named.dropFirst(asked).allSatisfy { $0 == nil })

        // The window opens: the window's poll, with the claude the app names, as before.
        await link.events.opened()
        asked = core.named.count
        try await until { core.named.count >= asked + 5 }
        #expect(core.named.dropFirst(asked).allSatisfy { $0 == "/Users/someone/.local/bin/claude" })
        // Whether the app wants the closed window's poll changes nothing while the window is open.
        await want(islandShown: false, settings: questionsOff)
        await want(islandShown: true, settings: questionsOff)
        asked = core.named.count
        try await until { core.named.count >= asked + 3 }
        #expect(core.named.dropFirst(asked).allSatisfy { $0 == "/Users/someone/.local/bin/claude" })

        // The window closes while the app wants it: the closed window's poll, naming no claude.
        await link.events.closed()
        asked = core.named.count
        try await until { core.named.count >= asked + 2 }
        #expect(core.named.dropFirst(asked).allSatisfy { $0 == nil })
        // Turned off with the window closed, it stops.
        await want(islandShown: false, settings: questionsOff)
        await link.poller?.roundsDone()
        asked = core.named.count
        try await Task.sleep(for: .milliseconds(400))
        #expect(core.named.count == asked)
        // And the window that opens and closes again leaves it off.
        await link.events.opened()
        try await until { core.named.count > asked }
        await link.events.closed()
        asked = core.named.count
        try await Task.sleep(for: .milliseconds(400))
        #expect(core.named.count == asked)
    }

    /// CC-64's rule holds for the closed window's poll too: a round queued before the window opens
    /// or closes asks nothing after it, whichever poll it was of.
    @Test func aRoundUnderWayAsTheWindowOpensOrClosesSendsNothingAfterTheChangeWhileTheAppWantsThePoll() async throws {
        let core = SessionsCore(view: SessionsFixturesForLink.view(terminals: 2))
        let files = Self.files(programs: ["/Users/someone/.local/bin/claude", "/Users/someone/tools/claude"])
        let link = SessionsLink(
            core: core, store: MacSetupStore(holding: [:]), files: files, home: "/Users/someone", interval: .seconds(60),
            closedInterval: .seconds(60))
        let model = model(link)
        let poller = try #require(link.poller)

        // The window is open, and the app wants the closed window's poll: the window's asks.
        core.hold()
        await link.events.opened()
        try await until { core.named.count == 1 }
        await link.pollWhileClosed(true)
        #expect(core.named == ["/Users/someone/.local/bin/claude"])
        // Another round of the window's queues behind it: the person chose another claude.
        let choosing = Task { await link.choose(.program(.claude), path: "/Users/someone/tools/claude") }
        try await until { model.state.mac.programs[.claude] == .chosen("/Users/someone/tools/claude") }
        // The window closes while the first round is under way; then the core answers it. The
        // round queued asks nothing: the closed window's poll asks, naming no claude.
        await poller.windowClosed()
        core.release()
        await choosing.value
        try await until { core.named.count == 2 }
        await poller.roundsDone()
        #expect(core.named == ["/Users/someone/.local/bin/claude", nil])
        // A fixed wait, for nothing more to happen in it: the next round is a minute away.
        try await Task.sleep(for: .milliseconds(100))
        #expect(core.named.count == 2)

        // The closed window's poll has a round under way as the window opens: nothing of the
        // closed window's is asked after the open, and the window's asks with its claude.
        core.hold()
        await poller.pollWhileClosed(false)
        await poller.pollWhileClosed(true)
        try await until { core.named.count == 3 }
        #expect(core.named.last == .some(nil))
        await link.events.opened()
        core.release()
        try await until { core.named.count == 4 }
        await poller.roundsDone()
        #expect(core.named.last == "/Users/someone/tools/claude")
        try await Task.sleep(for: .milliseconds(100))
        #expect(core.named.count == 4)

        // Turned off while a round of the closed window's is under way: nothing after it.
        await link.events.closed()
        try await until { core.named.count == 5 }
        core.hold()
        await poller.pollWhileClosed(false)
        await poller.pollWhileClosed(true)
        try await until { core.named.count == 6 }
        await link.pollWhileClosed(false)
        core.release()
        await poller.roundsDone()
        try await Task.sleep(for: .milliseconds(100))
        #expect(core.named.count == 6)
        #expect(core.named.suffix(2) == [nil, nil])
    }

    // MARK: - The checkout

    @Test func aCheckoutIsTakenOnceTheCoreAcceptsItAndARefusalIsSaidAndKeepsTheOneBefore() async throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let core = SessionsCore(view: SessionsFixturesForLink.view(terminals: 0)) { params in
            switch params.path {
            case "/Users/someone/code/cc-app": CheckoutCheck.Result(board: params.board, path: params.path, status: .ok, checkout: params.path)
            case "/Users/someone/code/cc-app/app":
                CheckoutCheck.Result(board: params.board, path: params.path, status: .refused, reason: .notTopLevel, top: "/Users/someone/code/cc-app")
            default: throw CoreProcess.Failure.timedOut
            }
        }
        let link = SessionsLink(core: core, store: MacSetupStore(defaults: defaults), files: Self.files(programs: []), home: "/Users/someone")
        let model = model(link)

        await link.choose(.checkout(Self.ccApp), path: "/Users/someone/code/cc-app")
        #expect(model.state.mac.checkouts == [Self.ccApp: "/Users/someone/code/cc-app"])
        #expect(defaults.dictionary(forKey: AppDefaults.checkouts) as? [String: String] == ["pow/cc-app": "/Users/someone/code/cc-app"])
        #expect(core.checked == [CheckoutCheck.Params(board: "pow/cc-app", path: "/Users/someone/code/cc-app")])

        await link.choose(.checkout(Self.ccApp), path: "/Users/someone/code/cc-app/app")
        let refusal = try #require(model.state.mac.refusals[.checkout(Self.ccApp)])
        #expect(
            SessionsPresenter.refusalWords(refusal)
                == "/Users/someone/code/cc-app/app is inside the checkout /Users/someone/code/cc-app, not its top folder. Choose /Users/someone/code/cc-app.")
        #expect(model.state.mac.checkouts == [Self.ccApp: "/Users/someone/code/cc-app"])
        #expect(model.state.mac.checking.isEmpty)

        await link.choose(.checkout(Self.ccApp), path: "/Users/someone/slow")
        #expect(model.state.mac.refusals[.checkout(Self.ccApp)] == .unchecked(path: "/Users/someone/slow", trouble: "CC's core did not answer in time."))
        // Without a core, nothing is checked, and it says so.
        let alone = SessionsLink(core: nil, store: MacSetupStore(holding: [:]), files: Self.files(programs: []), home: "/Users/someone")
        await alone.choose(.checkout(Self.ccApp), path: "/Users/someone/code/cc-app")
        #expect(alone.setup.refusals[.checkout(Self.ccApp)] == .unchecked(path: "/Users/someone/code/cc-app", trouble: "CC's core has not started."))
        #expect(alone.setup.checkouts.isEmpty)
    }

    @Test func chooseOpensThePanelAndTakesWhatItGives() async throws {
        let core = SessionsCore(view: SessionsFixturesForLink.view(terminals: 0))
        let link = SessionsLink(core: core, store: MacSetupStore(holding: [:]), files: Self.files(programs: []), home: "/Users/someone")
        let model = model(link)
        let asked = Asked()
        link.panel = { choice in
            asked.choices.append(choice)
            return choice == .checkout(Self.ccApp) ? "/Users/someone/code/cc-app" : nil
        }
        model.actions.perform(.choose(.checkout(Self.ccApp)))
        try await until { model.state.mac.checkouts[Self.ccApp] != nil }
        #expect(model.state.mac.checkouts == [Self.ccApp: "/Users/someone/code/cc-app"])
        // Canceled: nothing changes.
        model.actions.perform(.choose(.program(.cycle)))
        try await until { asked.choices.count == 2 }
        #expect(asked.choices == [.checkout(Self.ccApp), .program(.cycle)])
        #expect(model.state.mac.refusals.isEmpty)
    }
}

/// The choices an open panel was opened for.
@MainActor
final class Asked {
    var choices: [MacChoice] = []
}

/// A view of this Mac's sessions with no session, and `terminals` live in herdr-core.
enum SessionsFixturesForLink {
    static func view(terminals: Int) -> SessionsView.Snapshot {
        SessionsView.Snapshot(
            sessions: SessionsView.Sessions(rows: []), herdr: SessionsView.Herdr(status: .running, terminals: terminals),
            hooks: SessionsView.Hooks(status: .listening), agents: SessionsView.Agents(status: .polling))
    }
}
