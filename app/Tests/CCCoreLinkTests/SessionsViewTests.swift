import Foundation
import Testing
@testable import CCCoreLink

/// sessions.view between the app and the real core (CC-52): the core listens for cc-hook in
/// a folder of its own under the TMPDIR the app passes it, runs the claude the app names, and
/// answers that nothing changed when nothing did.
@Suite struct SessionsViewTests {
    /// The real core takes a while to start on a loaded machine.
    let coldStart: Duration = .seconds(20)

    /// A short folder of the test's own: a socket's path must be short.
    static func shortFolder() throws -> URL {
        let url = URL(fileURLWithPath: "/tmp/ccl-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    /// A stand-in for `claude agents --json`, named claude as the core requires: written, as
    /// Fixtures.fakeCore writes its scripts, through a descriptor that closes on exec.
    static func standInClaude(_ script: String) throws -> URL {
        let url = try Fixtures.directory().appendingPathComponent("claude")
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

    @Test(.enabled(if: Fixtures.realCore != nil, "set CC_CORE_BIN to the compiled core"))
    func theRealCoreShowsThisMacsSessions() async throws {
        let tmp = try Self.shortFolder()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let pid = ProcessInfo.processInfo.processIdentifier
        let claude = try Self.standInClaude(
            #"echo '[{"cwd":"/","kind":"interactive","startedAt":1,"sessionId":"from-the-list","pid":\#(pid),"status":"idle"}]'"#)
        let bin = claude.deletingLastPathComponent()

        let core = CoreProcess(
            executable: try #require(Fixtures.realCore),
            appEnvironment: ["HOME": bin.path, "TMPDIR": tmp.path, "CC_SESSIONS_CANARY": "the app's own"]
        )
        try core.start()
        _ = try await core.hello(timeout: coldStart)
        var result = try await core.sessionsView(claude: claude.path, timeout: coldStart)
        let view = try #require(result.view)
        #expect(view.hooks == SessionsView.Hooks(status: .listening, socket: tmp.appendingPathComponent("cc-for-mac/hook.sock").path))
        #expect(view.agents == SessionsView.Agents(status: .polling))
        #expect(view.herdr.status == .missing)
        let row = try #require(view.sessions.rows.first { $0.id == "from-the-list" })
        #expect(row.state == .turnEnded && row.heardFrom == .agents && row.pid == Int(pid) && row.startedBy == .you)

        // Asked again with the revision it holds, the app gets no view while nothing changed.
        var unchanged = false
        for _ in 0..<5 where !unchanged {
            let again = try await core.sessionsView(claude: claude.path, holding: result.revision)
            unchanged = again.unchanged == true && again.view == nil
            result = again.view == nil ? result : again
        }
        #expect(unchanged)

        // A claude that is not an absolute path to a program named claude is refused.
        await #expect(
            throws: CoreProcess.Failure.refused(CoreError(code: .invalidParams, message: "$.params.claude is not in the expected form."))
        ) { try await core.sessionsView(claude: "claude") }

        core.stop()
        #expect(await core.waitForExit(timeout: .seconds(1)))
        #expect(!FileManager.default.fileExists(atPath: tmp.appendingPathComponent("cc-for-mac/hook.sock").path))
    }
}
