import Foundation
import Testing
@testable import CCCoreLink

/// Files the tests need: stand-in cores written as shell scripts, and the real core.
enum Fixtures {
    /// The compiled core, when the run names it in CC_CORE_BIN. Its tests are skipped otherwise.
    static var realCore: URL? {
        guard let path = ProcessInfo.processInfo.environment["CC_CORE_BIN"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    static func directory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cc-core-link-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func file(_ name: String, _ contents: String) throws -> URL {
        let url = try directory().appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// A stand-in core: a shell script run with the core's filtered environment.
    ///
    /// Written through a descriptor that closes on exec. The tests start processes in
    /// parallel, and one started while the script was open for writing would keep that
    /// descriptor, so that starting the script fails with "Text file busy".
    static func fakeCore(_ script: String) throws -> URL {
        let url = try directory().appendingPathComponent("fake-core")
        let bytes = Array(("#!/bin/sh\n" + script + "\n").utf8)
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o755)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        var written = 0
        while written < bytes.count {
            let count = bytes[written...].withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
            guard count > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            written += count
        }
        return url
    }

    /// A request line bigger than a pipe holds: written to a core that stops reading, it blocks.
    static let bigRequest = Data(repeating: 0x20, count: 1 << 20) + [0x0A]
}

extension CoreProcess {
    /// Waits until the core has written `text` to stderr: how a stand-in says how far it has got.
    func waitForStandardError(containing text: String, within limit: Duration = waitLimit) async throws {
        let deadline = ContinuousClock.now + limit
        while !standardErrorTail.contains(text) {
            try #require(ContinuousClock.now < deadline, "the stand-in never wrote \(text) to stderr")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Runs ``stopAndWait(timeout:)`` on a thread of its own, so that one that hangs
    /// fails the test instead of hanging the run. Nil if it was still waiting after `limit`,
    /// which only stops a hang: how long it took is the test's to check.
    func stopAndWaitOnAThreadOfItsOwn(timeout: Duration, within limit: Duration) async -> (exited: Bool, took: Duration)? {
        let outcome = StopOutcome()
        Thread.detachNewThread {
            let started = ContinuousClock.now
            let exited = self.stopAndWait(timeout: timeout)
            outcome.set((exited, ContinuousClock.now - started))
        }
        let deadline = ContinuousClock.now + limit
        while ContinuousClock.now < deadline {
            if let value = outcome.get() { return value }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return outcome.get()
    }
}

/// What stopAndWait returned and how long it took, handed from its thread to the test's.
private final class StopOutcome: @unchecked Sendable {
    private let lock = NSLock()
    private var value: (exited: Bool, took: Duration)?

    func set(_ value: (exited: Bool, took: Duration)) {
        lock.lock()
        self.value = value
        lock.unlock()
    }

    func get() -> (exited: Bool, took: Duration)? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

/// Every test here starts a process, so they run one at a time.
@Suite(.serialized) struct CoreProcessTests {
    /// The first launch of a freshly built core can be slow on a CI machine.
    let coldStart: Duration = .seconds(20)

    // MARK: Stand-in cores

    @Test func anAnswerSplitAcrossTwoWritesIsReadWhole() async throws {
        let core = CoreProcess(executable: try Fixtures.fakeCore("""
            read request
            printf '{"id":1,"res'
            sleep 0.2
            printf 'ult":{"name":"fake","version":"9.9.9","protocol":1}}\\n'
            cat > /dev/null
            """))
        try core.start()
        let hello = try await core.hello()
        #expect(hello == HelloResult(name: "fake", version: "9.9.9", protocol: 1))
        core.stop()
        #expect(await core.waitForExit(timeout: .seconds(1)))
    }

    @Test func answersInOneWriteReachTheirOwnRequestsWhateverTheirOrder() async throws {
        // A request is registered before it is written, and each is sent only once the
        // stand-in has said on stderr that it read the one before, so they wait in the
        // order 1, 2, 3. The answers come back in one write as 2, 3, 1: handed out
        // oldest first or newest first, rather than by id, they reach the wrong requests.
        let answers = try Fixtures.file("answers.txt", [2, 3, 1].map { id in
            #"{"id":\#(id),"result":{"name":"fake","version":"\#(id)","protocol":1}}"# + "\n"
        }.joined())
        let core = CoreProcess(executable: try Fixtures.fakeCore("""
            read first
            echo got-1 >&2
            read second
            echo got-2 >&2
            read third
            cat '\(answers.path)'
            cat > /dev/null
            """))
        try core.start()
        // Ids chosen here, so each answer can be checked against its own request.
        func send(_ id: Int) -> Task<Data, any Error> {
            Task { try await core.request(Data(#"{"id":\#(id),"method":"hello"}"#.utf8 + [0x0A]), id: id, timeout: .seconds(5)) }
        }
        let first = send(1)
        try await core.waitForStandardError(containing: "got-1")
        let second = send(2)
        try await core.waitForStandardError(containing: "got-2")
        let third = send(3)
        for (id, request) in [(1, first), (2, second), (3, third)] {
            let answer = String(decoding: try await request.value, as: UTF8.self)
            #expect(answer.contains(#""version":"\#(id)""#), "request \(id) got \(answer)")
        }
        core.stop()
        #expect(await core.waitForExit(timeout: .seconds(1)))
    }

    @Test(arguments: [
        #"{"result":{"name":"fake","version":"x","protocol":1}}"#,
        #"{"id":null,"result":{"name":"fake","version":"x","protocol":1}}"#,
        #"{"id":99,"result":{"name":"fake","version":"x","protocol":1}}"#,
        #"{"id":"1","result":{"name":"fake","version":"x","protocol":1}}"#,
        "[1,2,3]",
    ])
    func jsonThatAnswersNoRequestOfOursIsForeign(_ line: String) async throws {
        // The stand-in prints the line from a file, so the shell never parses it.
        let answer = try Fixtures.file("answer.txt", line + "\n")
        let core = CoreProcess(executable: try Fixtures.fakeCore("""
            read request
            cat '\(answer.path)'
            cat > /dev/null
            """))
        try core.start()
        await #expect(throws: CoreProcess.Failure.unexpectedOutput(line)) { try await core.hello() }
        #expect(await core.waitForExit(timeout: .seconds(1)))
    }

    @Test func aCoreThatExitsFailsTheRequestWithItsStatus() async throws {
        let core = CoreProcess(executable: try Fixtures.fakeCore("exit 3"))
        try core.start()
        await #expect(throws: CoreProcess.Failure.ended(status: 3)) { try await core.hello() }
    }

    @Test func exitedReturnsTheStatusAndTerminationStatusHoldsIt() async throws {
        // Coverage of exited() and its promise. Its ordering is kept by processDidExit,
        // and a regression there would fail this only by chance: the app does not rely on it.
        let core = CoreProcess(executable: try Fixtures.fakeCore("exit 3"))
        try core.start()
        #expect(await core.exited() == 3)
        #expect(core.terminationStatus == 3)
        // Asked again once the core has gone, it answers at once.
        #expect(await core.exited() == 3)
    }

    @Test func outputThatIsNotAnAnswerFailsTheRequestAndEndsTheCore() async throws {
        let core = CoreProcess(executable: try Fixtures.fakeCore("""
            echo 'Bun is a fast JavaScript runtime'
            cat > /dev/null
            """))
        try core.start()
        await #expect(throws: CoreProcess.Failure.unexpectedOutput("Bun is a fast JavaScript runtime")) {
            try await core.hello()
        }
        #expect(await core.waitForExit(timeout: .seconds(1)))
        // Once the core has said something foreign, nothing it says is trusted.
        await #expect(throws: CoreProcess.Failure.unexpectedOutput("Bun is a fast JavaScript runtime")) {
            try await core.hello()
        }
    }

    @Test func foreignOutputEndsACoreThatKeepsRunning() async throws {
        // `exec sleep` never reads its input, so closing it would not end this core:
        // only the kill that follows foreign output does.
        let core = CoreProcess(executable: try Fixtures.fakeCore("""
            echo junk
            exec sleep 30
            """))
        try core.start()
        await #expect(throws: CoreProcess.Failure.unexpectedOutput("junk")) { try await core.hello() }
        #expect(await core.waitForExit(timeout: .seconds(1)))
        #expect(core.terminationStatus == SIGKILL)
    }

    @Test func foreignOutputEndsTheCoreEvenWhileAWriteIsBlocked() async throws {
        // The stand-in reads one byte of a request too big for the pipe, so the write is
        // under way and blocked, then speaks out of turn and never reads again. Closing
        // its input would wait for that write forever: only a kill sent first ends it.
        let core = CoreProcess(executable: try Fixtures.fakeCore("""
            dd bs=1 count=1 of=/dev/null 2>/dev/null
            echo junk
            exec sleep 30
            """))
        try core.start()
        let request = Task { try await core.request(Fixtures.bigRequest, id: 1, timeout: .seconds(10)) }
        #expect(await core.waitForExit(timeout: .seconds(3)))
        #expect(core.terminationStatus == SIGKILL)
        // If the app did not end the core, the test does, so the request returns now.
        core.forceStop()
        await #expect(throws: CoreProcess.Failure.unexpectedOutput("junk")) { try await request.value }
    }

    @Test func aCoreThatDoesNotAnswerTimesOut() async throws {
        let core = CoreProcess(executable: try Fixtures.fakeCore("cat > /dev/null"))
        try core.start()
        await #expect(throws: CoreProcess.Failure.timedOut) { try await core.hello(timeout: .milliseconds(200)) }
        core.stop()
        #expect(await core.waitForExit(timeout: .seconds(1)))
    }

    @Test func theStandInSeesOnlyTheFilteredEnvironment() async throws {
        // The stand-in reports its environment as the version. `env` prints one variable a line.
        let core = CoreProcess(
            executable: try Fixtures.fakeCore("""
                read request
                names=$(env | cut -d= -f1 | sort | tr '\\n' ' ')
                printf '{"id":1,"result":{"name":"fake","version":"%s","protocol":1}}\\n' "$names"
                cat > /dev/null
                """),
            appEnvironment: ["PATH": "/opt/x/bin", "HOME": "/home/someone", "BUN_BE_BUN": "1", "BUN_OPTIONS": "--x"]
        )
        try core.start()
        let names = Set(try await core.hello().version.split(separator: " ").map(String.init))
        // A shell adds a few of its own (PWD, SHLVL, _); none of the app's others may appear.
        #expect(names.isSuperset(of: ["PATH", "HOME"]))
        #expect(names.isDisjoint(with: ["BUN_BE_BUN", "BUN_OPTIONS"]))
        core.stop()
        #expect(await core.waitForExit(timeout: .seconds(1)))
    }

    @Test func stopAndWaitReturnsOnceTheCoreHasExited() async throws {
        let core = CoreProcess(executable: try Fixtures.fakeCore("cat > /dev/null"))
        try core.start()
        let started = ContinuousClock.now
        #expect(core.stopAndWait(timeout: .seconds(1)))
        #expect(ContinuousClock.now - started < .seconds(1))
        #expect(await core.waitForExit(timeout: .seconds(1)))
    }

    @Test func stopAndWaitEndsACoreThatIgnoresItsInput() async throws {
        // `exec sleep` never reads stdin, so closing it changes nothing. Started from a
        // test's thread, it also inherits a mask that blocks SIGTERM on Linux.
        let core = CoreProcess(executable: try Fixtures.fakeCore("exec sleep 30"))
        try core.start()
        #expect(!core.stopAndWait(timeout: .milliseconds(300)))
        #expect(await core.waitForExit(timeout: .seconds(2)))
        #expect(core.terminationStatus == SIGKILL)
    }

    @Test func stopAndWaitKeepsItsDeadlineWhileAWriteIsBlocked() async throws {
        // The stand-in reads one byte of a request too big for the pipe, says so on
        // stderr, and never reads again: the write is under way and blocked, and
        // stopAndWait must not wait for it past its own deadline.
        let core = CoreProcess(executable: try Fixtures.fakeCore("""
            dd bs=1 count=1 of=/dev/null 2>/dev/null
            echo read-a-byte >&2
            exec sleep 30
            """))
        try core.start()
        // Whatever fails below, the stand-in does not run on for its 30 seconds.
        defer { core.forceStop() }
        let request = Task { try? await core.request(Fixtures.bigRequest, id: 1, timeout: .seconds(10)) }
        try await core.waitForStandardError(containing: "read-a-byte")

        let outcome = await core.stopAndWaitOnAThreadOfItsOwn(timeout: .milliseconds(300), within: waitLimit)
        let (exited, took) = try #require(outcome, "stopAndWait was still waiting after \(waitLimit)")
        #expect(!exited)
        #expect(took < .seconds(1))
        #expect(await core.waitForExit(timeout: .seconds(2)))
        #expect(core.terminationStatus == SIGKILL)
        core.forceStop()
        _ = await request.value
    }

    @Test func stopAndWaitWaitsForAWriteThatFinishes() async throws {
        // The stand-in reads one byte of a request too big for the pipe, says so, and
        // reads the rest half a second later. stopAndWait starts while the write is
        // blocked, waits for it to finish, then closes the input, and the stand-in
        // exits on its own.
        let core = CoreProcess(executable: try Fixtures.fakeCore("""
            dd bs=1 count=1 of=/dev/null 2>/dev/null
            echo read-a-byte >&2
            sleep 0.5
            exec cat > /dev/null
            """))
        try core.start()
        defer { core.forceStop() }
        let request = Task { try? await core.request(Fixtures.bigRequest, id: 1, timeout: .seconds(10)) }
        try await core.waitForStandardError(containing: "read-a-byte")

        let outcome = await core.stopAndWaitOnAThreadOfItsOwn(timeout: .seconds(3), within: waitLimit)
        let (exited, _) = try #require(outcome, "stopAndWait was still waiting after \(waitLimit)")
        #expect(exited)
        #expect(await core.waitForExit(timeout: .seconds(1)))
        #expect(core.terminationStatus == 0)
        _ = await request.value
    }

    @Test func stopAndWaitReportsACoreThatExitedWhileAProcessItLeftHoldsTheWrite() async throws {
        // The stand-in reads one byte of a request too big for the pipe, leaves behind
        // a process that holds its input for two seconds and never reads, and exits 0.
        // The write stays blocked after the core has gone, and stopAndWait must report
        // the exit at once, not wait for the write until its deadline and then try to
        // end the core. The process left behind closes every inherited descriptor above
        // 2 but its input: on Linux, Foundation hears of the exit only once nothing else
        // holds the socket it watches.
        let core = CoreProcess(executable: try Fixtures.fakeCore("""
            dd bs=1 count=1 of=/dev/null 2>/dev/null
            exec 3<&0
            bash -c 'for f in /dev/fd/*; do n=${f##*/}; [ "$n" -gt 2 ] && eval "exec $n>&-"; done; exec sleep 2' <&3 >/dev/null 2>&1 &
            exit 0
            """))
        try core.start()
        defer { core.forceStop() }
        let request = Task { try? await core.request(Fixtures.bigRequest, id: 1, timeout: .seconds(10)) }
        #expect(await core.waitForExit(timeout: .seconds(3)))
        #expect(core.terminationStatus == 0)

        let outcome = await core.stopAndWaitOnAThreadOfItsOwn(timeout: .seconds(1), within: waitLimit)
        let (exited, took) = try #require(outcome, "stopAndWait was still waiting after \(waitLimit)")
        #expect(exited)
        #expect(took < .milliseconds(500))
        // The write ends when the process left behind exits and its copy of the input closes.
        _ = await request.value
    }

    @Test func requestsBeforeStartOrAfterStopAreRefused() async throws {
        let core = CoreProcess(executable: try Fixtures.fakeCore("cat > /dev/null"))
        await #expect(throws: CoreProcess.Failure.notStarted) { try await core.hello() }
        try core.start()
        #expect(throws: CoreProcess.Failure.alreadyStarted) { try core.start() }
        core.stop()
        #expect(await core.waitForExit(timeout: .seconds(1)))
        // Refused for the app's own stop, not for the exit the stop caused.
        await #expect(throws: CoreProcess.Failure.stopped) { try await core.hello() }
    }

    // MARK: The real core

    @Test(.enabled(if: Fixtures.realCore != nil, "set CC_CORE_BIN to the compiled core"))
    func theRealCoreAnswersHelloAndExitsWhenItsInputCloses() async throws {
        let core = CoreProcess(executable: try #require(Fixtures.realCore))
        try core.start()
        let hello = try await core.hello(timeout: coldStart)
        #expect(hello.name == "cc-core")
        #expect(hello.protocol == appProtocolVersion)
        #expect(!hello.version.isEmpty)

        core.stop()
        #expect(await core.waitForExit(timeout: .seconds(1)))
        #expect(core.terminationStatus == 0)
    }

    @Test(.enabled(if: Fixtures.realCore != nil, "set CC_CORE_BIN to the compiled core"))
    func theRealCoreAnswersEvenWhenTheAppHasBunVariablesSet() async throws {
        let preload = try Fixtures.file("preload.js", #"console.log("INJECTED")"#)
        var app = ProcessInfo.processInfo.environment
        app["BUN_BE_BUN"] = "1"
        app["BUN_OPTIONS"] = "--preload=\(preload.path)"
        let core = CoreProcess(executable: try #require(Fixtures.realCore), appEnvironment: app)
        try core.start()
        let hello = try await core.hello(timeout: coldStart)
        #expect(hello.name == "cc-core")
        core.stop()
        #expect(await core.waitForExit(timeout: .seconds(1)))
    }

    // These two show that the filter matters: without it, the same variables take the
    // core over. If a bun release stops honouring them, these fail, and the comment
    // in CoreEnvironment should change with them.

    @Test(.enabled(if: Fixtures.realCore != nil, "set CC_CORE_BIN to the compiled core"))
    func withoutTheFilterBunBeBunMakesTheCoreTheBunCLI() async throws {
        let core = CoreProcess(
            executable: try #require(Fixtures.realCore),
            environment: ["PATH": CoreEnvironment.path, "BUN_BE_BUN": "1"],
            workingDirectory: URL(fileURLWithPath: "/")
        )
        try core.start()
        let failure = await #expect(throws: CoreProcess.Failure.self) { try await core.hello(timeout: coldStart) }
        guard case .unexpectedOutput(let text)? = failure else {
            Issue.record("expected bun's own help on stdout, got \(String(describing: failure))")
            return
        }
        #expect(text.hasPrefix("Bun is a fast JavaScript runtime"))
        #expect(await core.waitForExit(timeout: .seconds(1)))
    }

    @Test(.enabled(if: Fixtures.realCore != nil, "set CC_CORE_BIN to the compiled core"))
    func withoutTheFilterBunOptionsRunsCodeBeforeTheCore() async throws {
        let preload = try Fixtures.file("preload.js", #"console.log("INJECTED")"#)
        let core = CoreProcess(
            executable: try #require(Fixtures.realCore),
            environment: ["PATH": CoreEnvironment.path, "BUN_OPTIONS": "--preload=\(preload.path)"],
            workingDirectory: URL(fileURLWithPath: "/")
        )
        try core.start()
        await #expect(throws: CoreProcess.Failure.unexpectedOutput("INJECTED")) { try await core.hello(timeout: coldStart) }
        #expect(await core.waitForExit(timeout: .seconds(1)))
    }
}
