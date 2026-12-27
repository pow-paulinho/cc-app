import CCSessions
import CCStudioModel
import Foundation
import Testing

/// A session's terminal place (CC-61): the launch the view runs is the core's answer, checked,
/// and only an attach of the app's herdr-core; the place says in words why no terminal runs,
/// asks the core again when an attach ends, and never attaches again on its own.
/// The core's answers the tests give.
enum TerminalAnswers {
    static let hc = "/Applications/CC for Mac.app/Contents/MacOS/herdr-core"
    static let env = [
        "HC_SESSION=cc-for-mac", "HC_SOCKET=/var/folders/xy/T/cc-for-mac/hc.sock", "HOME=/Users/someone", "LANG=en_US.UTF-8",
        "PATH=/usr/bin:/bin:/usr/sbin:/sbin", "TERM=xterm-256color", "TMPDIR=/var/folders/xy/T/",
    ]

    static func ok(
        _ terminal: String = "t4", program: String = hc, argv: [String]? = nil, cwd: String = "/", env: [String] = env,
        cols: Int? = 120, rows: Int? = 40
    ) -> TerminalAttach.Result {
        TerminalAttach.Result(
            terminal: terminal, status: .ok, program: program, argv: argv ?? [program, "attach", "--", terminal], cwd: cwd, env: env,
            cols: cols, rows: rows)
    }

    static func refused(_ reason: TerminalAttach.Refusal, _ terminal: String = "t4") -> TerminalAttach.Result {
        TerminalAttach.Result(terminal: terminal, status: .refused, reason: reason)
    }

    /// Answers that are no launch, each with what is wrong with it.
    static let notLaunches: [(String, TerminalAttach.Result)] = [
        ("another terminal than asked", ok("t5")),
        ("a relative program", ok(program: "herdr-core")),
        ("another program", ok(program: "/bin/zsh")),
        ("a program named like it", ok(program: "/tmp/not-herdr-core")),
        ("an argv[0] that is not the program", ok(argv: ["/usr/bin/herdr-core", "attach", "--", "t4"])),
        ("an attach that only watches", ok(argv: [hc, "attach", "--observe", "--", "t4"])),
        ("an attach with no --", ok(argv: [hc, "attach", "t4"])),
        ("a command after the attach", ok(argv: [hc, "attach", "--", "t4", "extra"])),
        ("another subcommand", ok(argv: [hc, "list", "--", "t4"])),
        ("a relative folder", ok(cwd: "tmp")),
        ("an entry with no name", ok(env: ["=x"])),
        ("an entry with no value", ok(env: ["HOME"])),
        ("a name twice", ok(env: ["HOME=/a", "HOME=/b"])),
        ("a name that is no name", ok(env: ["1HOME=/a"])),
        ("a name with a space", ok(env: ["MY HOME=/a"])),
        ("a NUL in a value", ok(env: ["HOME=/a\u{0}b"])),
        ("a line break in the program", ok(program: "/a\n/herdr-core")),
        ("cols with no rows", ok(cols: 80, rows: nil)),
        ("no cells", ok(cols: 0, rows: 24)),
        ("too many cells", ok(cols: 10_001, rows: 24)),
    ]
}

@Suite @MainActor struct SessionTerminalTests {
    typealias Answers = TerminalAnswers

    static func ok(cols: Int? = 120, rows: Int? = 40, program: String = TerminalAnswers.hc) -> TerminalAttach.Result {
        TerminalAnswers.ok(program: program, cols: cols, rows: rows)
    }

    static func refused(_ reason: TerminalAttach.Refusal) -> TerminalAttach.Result {
        TerminalAnswers.refused(reason)
    }

    // MARK: - The launch

    @Test func theLaunchIsTheCoresAttachAsItIs() throws {
        let launch = try #require(TerminalLaunch(Self.ok(), for: "t4"))
        #expect(launch.terminal == "t4")
        #expect(launch.program == Answers.hc)
        #expect(launch.argv0 == Answers.hc)
        #expect(launch.arguments == ["attach", "--", "t4"])
        #expect(launch.environment == Answers.env)
        #expect(launch.directory == "/")
        #expect(launch.size == TerminalCells(cols: 120, rows: 40))
        #expect(TerminalLaunch(Self.ok(cols: nil, rows: nil), for: "t4")?.size == nil)
    }

    @Test(arguments: TerminalAnswers.notLaunches)
    func anyOtherAnswerIsNoLaunch(_ what: String, _ result: TerminalAttach.Result) {
        #expect(TerminalLaunch(result, for: "t4") == nil, "\(what)")
    }

    @Test func aRefusalIsNoLaunch() {
        #expect(TerminalLaunch(Self.refused(.notListed), for: "t4") == nil)
        var odd = Self.ok()
        odd.reason = .terminalEnded
        #expect(TerminalLaunch(odd, for: "t4") == nil)
    }

    // MARK: - The words

    @Test func everyRefusalHasWordsAndAnEndedTerminalOffersNoTryAgain() {
        for reason in TerminalAttach.Refusal.allCases {
            let notice = SessionTerminalNotice.refused(reason)
            #expect(!notice.title.isEmpty && notice.text?.isEmpty == false, "\(reason)")
            #expect(notice.title.first?.isUppercase == true || notice.title.hasPrefix("herdr-core"), "\(reason)")
        }
        #expect(SessionTerminalNotice.refused(.terminalEnded).reopen == nil)
        #expect(SessionTerminalNotice.refused(.herdrNotRunning).reopen == "Try again")
        #expect(SessionTerminalNotice.detached.reopen == "Open the terminal")
        #expect(SessionTerminalNotice.detached.voiceOver == "The terminal is closed. The session runs on in herdr-core.")
    }

    // MARK: - The model

    /// The core's answer for a terminal, which waits until the test gives it, oldest first.
    final class HeldCore: @unchecked Sendable {
        private let lock = NSLock()
        private var _asked: [String] = []
        private var waiting: [CheckedContinuation<TerminalAttach.Result, any Error>] = []

        var asked: [String] {
            lock.lock()
            defer { lock.unlock() }
            return _asked
        }

        var waitingCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return waiting.count
        }

        func attach(_ terminal: String) async throws -> TerminalAttach.Result {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                _asked.append(terminal)
                waiting.append(continuation)
                lock.unlock()
            }
        }

        func answer(_ result: Result<TerminalAttach.Result, any Error>) {
            lock.lock()
            let continuation = waiting.isEmpty ? nil : waiting.removeFirst()
            lock.unlock()
            continuation?.resume(with: result)
        }
    }

    struct Silent: Error {}

    @MainActor final class Rig {
        let core = HeldCore()
        var changes = 0
        let model: SessionTerminalModel

        init(terminal: String = "t4") {
            let core = core
            model = SessionTerminalModel(terminal: terminal) { try await core.attach($0) }
            model.onChange = { [weak self] in self?.changes += 1 }
        }

        /// Answers the oldest question, and waits until the screen changes.
        func answer(
            _ result: Result<TerminalAttach.Result, any Error>, sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            try await until(sourceLocation: sourceLocation) { core.waitingCount > 0 }
            let before = model.screen
            core.answer(result)
            try await until(sourceLocation: sourceLocation) { model.screen != before }
        }
    }

    @Test func itAsksTheCoreOnceAndRunsTheLaunchItChecked() async throws {
        let rig = Rig()
        #expect(rig.model.screen == .asking(.opening))
        rig.model.open()
        rig.model.open()
        try await until { rig.core.waitingCount == 1 }
        #expect(rig.core.asked == ["t4"])
        try await rig.answer(.success(Self.ok()))
        #expect(rig.model.screen == .attached(try #require(TerminalLaunch(Self.ok(), for: "t4"))))
        // Opened again while the attach runs: nothing is asked.
        rig.model.open()
        // A fixed wait, for nothing to happen in it: no second question.
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.core.asked == ["t4"])
        #expect(rig.changes == 1)
    }

    @Test(arguments: TerminalAttach.Refusal.allCases)
    func aRefusalIsSaidInWords(_ reason: TerminalAttach.Refusal) async throws {
        let rig = Rig()
        rig.model.open()
        try await rig.answer(.success(Self.refused(reason)))
        #expect(rig.model.screen == .closed(.refused(reason)))
    }

    @Test func aCoreThatDoesNotAnswerAndAnAnswerThatIsNoLaunchAreSaidInWords() async throws {
        let rig = Rig()
        rig.model.open()
        try await rig.answer(.failure(Silent()))
        #expect(rig.model.screen == .closed(.coreSilent))
        rig.model.open()
        #expect(rig.model.screen == .asking(.opening))
        try await rig.answer(.success(Self.ok(program: "/bin/zsh")))
        #expect(rig.model.screen == .closed(.notRunnable))
        #expect(rig.core.asked == ["t4", "t4"])
    }

    @Test func whenTheAttachEndsItAsksWhyAndWaitsForThePerson() async throws {
        let rig = Rig()
        rig.model.open()
        try await rig.answer(.success(Self.ok()))
        // The person detached: the session's terminal runs on.
        rig.model.ended(status: 0)
        #expect(rig.model.screen == .asking(.closing))
        try await rig.answer(.success(Self.ok()))
        #expect(rig.model.screen == .closed(.detached))
        // A fixed wait, for nothing to happen in it: the place waits for the person, and asks nothing.
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.core.asked.count == 2)
        // Opened again: attached again.
        rig.model.open()
        try await rig.answer(.success(Self.ok()))
        #expect(rig.model.screen == .attached(try #require(TerminalLaunch(Self.ok(), for: "t4"))))
        // The terminal ended under it: said so, with no try again.
        rig.model.ended(status: 1)
        try await rig.answer(.success(Self.refused(.terminalEnded)))
        #expect(rig.model.screen == .closed(.terminalEnded))
    }

    @Test func anAttachThatDidNotStartIsSaidInWords() async throws {
        let rig = Rig()
        rig.model.failedToStart()
        #expect(rig.model.screen == .asking(.opening))
        rig.model.open()
        try await rig.answer(.success(Self.ok()))
        rig.model.failedToStart()
        #expect(rig.model.screen == .closed(.failedToStart))
        // An end reported after it changes nothing.
        rig.model.ended(status: 127)
        #expect(rig.model.screen == .closed(.failedToStart))
    }

    @Test func aClosedPlaceDropsTheAnswerAndAsksAgainWhenOpenedAgain() async throws {
        let rig = Rig()
        rig.model.open()
        try await until { rig.core.waitingCount == 1 }
        rig.model.close()
        rig.core.answer(.success(Self.ok()))
        // A fixed wait, for nothing to happen in it: the answer reaches no screen.
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.model.screen == .asking(.opening))
        #expect(rig.changes == 0)
        // Opened again: asked again, and attached.
        rig.model.open()
        try await rig.answer(.success(Self.ok()))
        #expect(rig.core.asked == ["t4", "t4"])
        let launch = try #require(TerminalLaunch(Self.ok(), for: "t4"))
        #expect(rig.model.screen == .attached(launch))
        // Closed while attached: the attach ends with it, and its end is no news.
        rig.model.close()
        #expect(rig.model.screen == .asking(.opening))
        rig.model.ended(status: 0)
        rig.model.failedToStart()
        // A fixed wait, for nothing to happen in it: no question, and no words.
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.model.screen == .asking(.opening))
        #expect(rig.core.asked.count == 2)
    }

    // MARK: - The fit

    @Test func itOpensAtTheSessionsSizeFromTheTopLeftAndFillsOnceThePlaceChanges() {
        var fit = TerminalFit()
        let session = CGSize(width: 600, height: 400)
        #expect(fit.frame(in: CGSize(width: 800, height: 500), session: session) == CGRect(x: 0, y: 100, width: 600, height: 400))
        #expect(fit.frame(in: CGSize(width: 800, height: 500), session: session) == CGRect(x: 0, y: 100, width: 600, height: 400))
        #expect(!fit.fills)
        // The person resizes the window: the terminal fills it from now on, even back at the first size.
        #expect(fit.frame(in: CGSize(width: 900, height: 500), session: session) == CGRect(x: 0, y: 0, width: 900, height: 500))
        #expect(fit.fills)
        #expect(fit.frame(in: CGSize(width: 800, height: 500), session: session) == CGRect(x: 0, y: 0, width: 800, height: 500))
    }

    @Test func aSessionThatDoesNotFitOrHasNoSizeFillsThePlace() {
        var fit = TerminalFit()
        #expect(fit.frame(in: CGSize(width: 500, height: 500), session: CGSize(width: 1400, height: 300)) == CGRect(x: 0, y: 0, width: 500, height: 500))
        var sizeless = TerminalFit()
        #expect(sizeless.frame(in: CGSize(width: 500, height: 500), session: nil) == CGRect(x: 0, y: 0, width: 500, height: 500))
        // No size yet: nothing is kept as the size the place opened at.
        var empty = TerminalFit()
        #expect(empty.frame(in: .zero, session: CGSize(width: 10, height: 10)) == .zero)
        #expect(empty.opened == nil)
    }
}
