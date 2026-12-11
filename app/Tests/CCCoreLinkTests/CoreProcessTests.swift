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
    static func fakeCore(_ script: String) throws -> URL {
        let url = try file("fake-core", "#!/bin/sh\n" + script + "\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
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

    @Test func twoAnswersInOneWriteReachTheirOwnRequests() async throws {
        // The stand-in says on stderr when it has read the first request, then answers
        // both in one write, the second first. A request is registered before it is
        // written, so the second is sent only once the first is waiting: an answer
        // routed by order rather than by id reaches the wrong request.
        let core = CoreProcess(executable: try Fixtures.fakeCore("""
            read first
            echo read-first >&2
            read second
            printf '{"id":2,"result":{"name":"fake","version":"two","protocol":1}}\\n{"id":1,"result":{"name":"fake","version":"one","protocol":1}}\\n'
            cat > /dev/null
            """))
        try core.start()
        // Ids chosen here, so each answer can be checked against its own request.
        let first = Task {
            try await core.request(Data(#"{"id":1,"method":"hello"}"#.utf8 + [0x0A]), id: 1, timeout: .seconds(5))
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while !core.standardErrorTail.contains("read-first") {
            try #require(ContinuousClock.now < deadline, "the stand-in never read the first request")
            try await Task.sleep(for: .milliseconds(5))
        }
        let second = Task {
            try await core.request(Data(#"{"id":2,"method":"hello"}"#.utf8 + [0x0A]), id: 2, timeout: .seconds(5))
        }
        let one = try await first.value
        let two = try await second.value
        #expect(String(decoding: one, as: UTF8.self).contains(#""version":"one""#))
        #expect(String(decoding: two, as: UTF8.self).contains(#""version":"two""#))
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
        // A core that never reads, and a request bigger than a pipe holds: the write
        // blocks, and stopAndWait must not wait for it past its own deadline.
        let core = CoreProcess(executable: try Fixtures.fakeCore("exec sleep 30"))
        try core.start()
        let big = Data(repeating: 0x20, count: 1 << 20) + [0x0A]
        let request = Task { try? await core.request(big, id: 1, timeout: .seconds(10)) }
        try await Task.sleep(for: .milliseconds(200))

        // On a thread of its own, so a stopAndWait that hangs fails this test instead
        // of hanging the run: past two seconds the test ends the core itself.
        final class Outcome: @unchecked Sendable {
            private let lock = NSLock()
            private var value: (exitedOnItsOwn: Bool, took: Duration)?
            func set(_ value: (exitedOnItsOwn: Bool, took: Duration)) {
                lock.lock()
                self.value = value
                lock.unlock()
            }
            func get() -> (exitedOnItsOwn: Bool, took: Duration)? {
                lock.lock()
                defer { lock.unlock() }
                return value
            }
        }
        let outcome = Outcome()
        Thread.detachNewThread {
            let started = ContinuousClock.now
            let exited = core.stopAndWait(timeout: .milliseconds(300))
            outcome.set((exited, ContinuousClock.now - started))
        }
        let deadline = ContinuousClock.now + .seconds(2)
        var result = outcome.get()
        while result == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
            result = outcome.get()
        }
        if result == nil { _ = kill(core.processIdentifier, SIGKILL) }

        let (exitedOnItsOwn, took) = try #require(result, "stopAndWait was still waiting after two seconds")
        #expect(!exitedOnItsOwn)
        #expect(took < .seconds(1))
        #expect(await core.waitForExit(timeout: .seconds(2)))
        #expect(core.terminationStatus == SIGKILL)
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
