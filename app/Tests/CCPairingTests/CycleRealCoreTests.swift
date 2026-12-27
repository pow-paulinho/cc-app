import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// Close and send back in the task's own worktree through the real core (CC-62), in a checkout
/// made with /usr/bin/git and a worktree of it with CC-14's branch checked out, with a stand-in
/// cycle that records its arguments, its folder and its environment, then prints what it is
/// told to and ends as it is told to. The desk looks for the worktree through the core; nothing
/// runs before Touch ID's stand-in passes, then the core runs the stand-in once, in the
/// worktree, with exactly the arguments the person confirmed, and the sheet shows its words.
@MainActor @Suite(.serialized) struct CycleRealCoreTests {
    typealias Checkouts = SessionsRealCoreTests
    let board = BoardName(tenant: "pow", repo: "cc-app")!
    let branch = "task/CC-14-the-studio-window"

    /// Touch ID's stand-in: it answers `answer`, and records that it was asked.
    final class Authenticator: WriteAuthenticating, @unchecked Sendable {
        let answer: WriteAuthentication
        private let lock = NSLock()
        private var reasons: [String] = []

        init(_ answer: WriteAuthentication) {
            self.answer = answer
        }

        var asked: [String] { lock.withLock { reasons } }

        func authenticate(reason: String) async -> WriteAuthentication {
            lock.withLock { reasons.append(reason) }
            return answer
        }
    }

    /// The stand-in cycle and the folder it records in: each run writes its arguments one a
    /// line, its folder and its environment, and adds a line to `runs`; then it prints `stdout`
    /// and `stderr`, and ends with `exit`.
    struct StandIn {
        let folder: URL
        var path: String { folder.appendingPathComponent("cycle").path }

        static let script = """
            #!/bin/sh
            here=$(cd "$(dirname "$0")" && pwd -P)
            : > "$here/argv"
            for argument in "$@"; do printf '%s\\n' "$argument" >> "$here/argv"; done
            pwd -P > "$here/cwd"
            env > "$here/env"
            echo run >> "$here/runs"
            cat "$here/stdout"
            cat "$here/stderr" >&2
            exit "$(cat "$here/exit")"

            """

        init(in folder: URL) throws {
            self.folder = folder
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Written through a descriptor that closes on exec, as the stand-in core is: a process
            // the tests start meanwhile would keep it open, and running the file would fail.
            let bytes = Array(Self.script.utf8)
            let descriptor = open(folder.appendingPathComponent("cycle").path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o755)
            guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            defer { close(descriptor) }
            var written = 0
            while written < bytes.count {
                let count = bytes[written...].withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
                guard count > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                written += count
            }
            try answer(stdout: "", stderr: "", exit: 0)
        }

        func answer(stdout: String, stderr: String, exit: Int) throws {
            try Data(stdout.utf8).write(to: folder.appendingPathComponent("stdout"))
            try Data(stderr.utf8).write(to: folder.appendingPathComponent("stderr"))
            try Data("\(exit)\n".utf8).write(to: folder.appendingPathComponent("exit"))
        }

        func read(_ name: String) -> String? {
            try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
        }

        var runs: Int { read("runs")?.split(separator: "\n").count ?? 0 }
        var arguments: [String] { read("argv")?.split(separator: "\n", omittingEmptySubsequences: false).dropLast().map(String.init) ?? [] }
        var folderItRanIn: String? { read("cwd")?.trimmingCharacters(in: .newlines) }
        var environment: [String] { read("env")?.split(separator: "\n").map(String.init) ?? [] }
    }

    /// Waits until `condition` holds, letting the main actor run meanwhile.
    func until(
        within limit: Duration = .seconds(30), sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + limit
        while !condition() {
            try #require(ContinuousClock.now < deadline, "never got there", sourceLocation: sourceLocation)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// A close or a send-back of CC-14, In Review, on `branch`, with what was typed.
    func move(_ step: TaskMove.Step, typed: [TaskMove.Field: String], task: String = "CC-14", branch: String? = nil) -> ProposedWrite {
        var move = TaskMove(step: step, task: task, state: "In Review", context: TaskMove.Context(branch: branch ?? self.branch))
        for (field, text) in typed { move.set(field, text) }
        return ProposedWrite(board: board, move: move)
    }

    @Test(.enabled(if: Fixtures.realCore != nil, "set CC_CORE_BIN to the compiled core"))
    func aConfirmedCloseAndSendBackRunAsCycleInTheTasksWorktreeOnceAndNothingElseRunsIt() async throws {
        let root = try Fixtures.directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let checkout = try Checkouts.checkout(root.appendingPathComponent("cc-app"), naming: "pow/cc-app")
        let worktree = root.appendingPathComponent("cc-14-wt")
        try Checkouts.git(checkout, "worktree", "add", "-q", "-b", branch, worktree.path)
        let cycle = try StandIn(in: root.appendingPathComponent("bin"))

        let core = CoreProcess(executable: try #require(Fixtures.realCore), appEnvironment: ["HOME": root.path, "CC_CANARY": "kept out"])
        try core.start()
        defer { core.stop() }
        _ = try await core.hello(timeout: .seconds(20))
        let studio = StudioFixtures.model(StudioState(paired: [board]))
        studio.macChanged(MacSetup(checkouts: [board: Checkouts.real(checkout)], programs: [.cycle: .chosen(cycle.path)]))

        // Touch ID cancelled: the look ran, cycle did not.
        let cancels = Authenticator(.cancelled)
        let cancelling = WriteLink.desk(core: core, studio: studio, authenticator: cancels)
        let declined = try #require(cancelling.propose(move(.close, typed: [:])))
        try await until { declined.screen.lede.hasPrefix("This runs") }
        declined.confirm()
        try await until { cancels.asked.count == 1 && declined.state == .ready(note: "Touch ID was cancelled, so nothing was sent.") }
        declined.cancel()
        #expect(cycle.runs == 0)

        // Close: found, confirmed, run once in the worktree with each link and the override.
        let passes = Authenticator(.passed)
        let desk = WriteLink.desk(core: core, studio: studio, authenticator: passes)
        try cycle.answer(stdout: MoveFixtures.closePassed, stderr: "", exit: 0)
        let close = try #require(desk.propose(move(.close, typed: [
            .evidence: "https://github.com/pow/cc-app/pull/41\nhttps://github.com/pow/cc-app/commit/6d5df08",
            .override: "The formatter moved two files, nothing else.",
        ])))
        try await until { close.screen.lede.hasPrefix("This runs") }
        guard case .move(let found) = close.write.kind, case .cycle(let place, let foundWorktree)? = found.way else {
            Issue.record("the worktree was not found: \(close.screen.facts)")
            return
        }
        #expect(Checkouts.real(URL(fileURLWithPath: foundWorktree)) == Checkouts.real(worktree))
        #expect(place == CyclePlace(cycle: cycle.path, checkout: Checkouts.real(checkout), branch: branch))
        #expect(close.screen.lede == "This runs cycle verify --close in \(foundWorktree), once, after Touch ID or your Mac's password. Nothing runs before.")
        #expect(cycle.runs == 0)
        close.confirm()
        try await until { close.state.isOver }
        #expect(passes.asked == ["close CC-14 of pow/cc-app by running cycle verify --close in \(foundWorktree)"])
        #expect(close.state == .ran(CycleRan(end: .done, stdout: MoveFixtures.closePassed)))
        #expect(cycle.runs == 1)
        #expect(cycle.arguments == [
            "verify", "--close", "--evidence", "https://github.com/pow/cc-app/pull/41", "--evidence", "https://github.com/pow/cc-app/commit/6d5df08",
            "--override", "The formatter moved two files, nothing else.",
        ])
        #expect(cycle.folderItRanIn == Checkouts.real(worktree))
        // Its environment is the core's own making: HOME, a fixed PATH with cycle's folder first,
        // and the C locale; nothing of the app's or the core's.
        let environment = cycle.environment
        #expect(environment.contains("HOME=\(root.path)"))
        #expect(environment.contains("PATH=\(cycle.folder.path):/usr/bin:/bin:/usr/sbin:/sbin"))
        #expect(environment.contains("LC_ALL=C"))
        #expect(!environment.contains { $0.hasPrefix("CC_") || $0.hasPrefix("TMPDIR=") || $0.hasPrefix("LANG=") })
        close.cancel()

        // Send back, refused by the board as cycle says it: its words, whole, and its exit.
        let refusal = """

            CC-14 was not started:

              board — the board could not start the task — it answered 503 and gave no reason

            The task is in In Review, and this shell is now on `task/CC-14-the-studio-window` — the branch its grant binds when it starts.
            This is the board or the connection, not your task — wait a moment and run `cycle start CC-14` again; if it keeps failing, `cycle doctor` says why.


            """
        try cycle.answer(stdout: refusal, stderr: "", exit: 1)
        let sendBack = try #require(desk.propose(move(.sendBack, typed: [.reason: "Shift-Tab skips the chips; see the review."])))
        try await until { sendBack.screen.lede.hasPrefix("This runs") }
        sendBack.confirm()
        try await until { sendBack.state.isOver }
        #expect(sendBack.state == .ran(CycleRan(end: .refused(exit: 1), stdout: refusal)))
        #expect(sendBack.screen.printed?.text.hasPrefix("CC-14 was not started:") == true)
        #expect(cycle.runs == 2)
        #expect(cycle.arguments == ["start", "CC-14", "--reason", "Shift-Tab skips the chips; see the review."])
        sendBack.cancel()

        // A task whose branch no worktree has goes to the board, saying why, and runs nothing.
        let other = try #require(desk.propose(move(.close, typed: [:], task: "CC-15", branch: "task/CC-15-elsewhere")))
        try await until { other.screen.facts.contains { $0.label == "Why" } }
        #expect(other.screen.facts.first { $0.label == "Why" }?.value == "No worktree of \(Checkouts.real(checkout)) has task/CC-15-elsewhere checked out.")
        #expect(other.write.cycleRun == nil)
        other.cancel()
        #expect(cycle.runs == 2)
    }
}
