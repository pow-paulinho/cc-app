import Foundation
import Testing

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

extension Fixtures {
    /// Writes `contents` to `url` as a program a test runs: a stand-in for the core, for cycle or
    /// for claude (CC-71). The bytes go to a file in a folder of their own, which nothing runs, and
    /// /usr/bin/install, a process of its own that starts none, copies them to `url` with mode 755.
    ///
    /// So this process never holds the program open for writing. The tests start processes in
    /// parallel, and one started while it did would hold that descriptor from its fork to its exec,
    /// even a descriptor that closes on exec: the program run in that moment fails with "Text file
    /// busy", as a stand-in core did on a loaded machine. Once install has exited, no process holds
    /// the program open for writing.
    ///
    /// Nor does this process open a pipe for install (CC-86). A program another test starts in
    /// that moment would hold the pipe's end too, and reading install's words to their end would
    /// wait for that program to exit, which a test waiting on the main actor ends: a Swift run hung
    /// so in CCPairingTests. install is started by posix_spawn, its standard error goes to a file
    /// beside the bytes, which only install opens, and it is waited for by its pid alone.
    static func executable(_ contents: String, at url: URL) throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let bytes = folder.appendingPathComponent("bytes")
        let said = folder.appendingPathComponent("said")
        try Data(contents.utf8).write(to: bytes)
        let status = try spawned("/usr/bin/install", ["-c", "-m", "755", bytes.path, url.path], errors: said.path)
        let words = String(decoding: (try? Data(contentsOf: said)) ?? Data(), as: UTF8.self)
        try #require(status == 0, "install did not write \(url.path): \(words)")
    }

    /// Runs the program at `path` with `arguments` and an empty environment, its standard input on
    /// /dev/null and its standard output and error in the files at `output` and `errors`, which
    /// the program opens and this process does not; waits for it by its pid, and gives its exit
    /// status, or -1 when a signal ended it (CC-86).
    static func spawned(_ path: String, _ arguments: [String], output: String = "/dev/null", errors: String) throws -> Int32 {
        #if canImport(Darwin)
            var actions: posix_spawn_file_actions_t? = nil
        #else
            var actions = posix_spawn_file_actions_t()
        #endif
        try spawnCall(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        try spawnCall(posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0))
        try spawnCall(posix_spawn_file_actions_addopen(&actions, 1, output, O_WRONLY | O_CREAT | O_TRUNC, 0o600))
        try spawnCall(posix_spawn_file_actions_addopen(&actions, 2, errors, O_WRONLY | O_CREAT | O_TRUNC, 0o600))
        let argv: [UnsafeMutablePointer<CChar>?] = ([path] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        let environment: [UnsafeMutablePointer<CChar>?] = [nil]
        var pid = pid_t()
        try spawnCall(posix_spawn(&pid, path, &actions, nil, argv, environment))
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 {
            guard errno == EINTR else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .ECHILD) }
        }
        // WIFEXITED and WEXITSTATUS, which Swift does not import.
        return status & 0x7f == 0 ? (status >> 8) & 0xff : -1
    }

    /// Throws what a posix_spawn call returned, which it does not leave in errno.
    private static func spawnCall(_ result: Int32) throws {
        guard result != 0 else { return }
        throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EIO)
    }
}

/// The one way this target's tests write a program they run (CC-71).
@Suite struct StandInTests {
    /// What the helper writes is a program, mode 755, that holds every byte it was given and no
    /// other: characters of more than one byte, many lines, and no newline at the end. Run, it
    /// prints what it says. Nothing else is written beside it, in a folder that also holds what
    /// a stand-in cycle records.
    @Test func aStandInIsAProgramThatHoldsExactlyTheBytesItWasGiven() throws {
        let folder = try Fixtures.directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("stand-in")
        let filler = String(repeating: "# A line of the stand-in's own, one of many.\n", count: 4_000)
        let contents = "#!/bin/sh\n" + filler + "printf '%s' 'ran: é, ✓'"
        try Fixtures.executable(contents, at: url)

        #expect(try Data(contentsOf: url) == Data(contents.utf8))
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(attributes[.type] as? FileAttributeType == .typeRegular)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o755)
        #expect(FileManager.default.isExecutableFile(atPath: url.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["stand-in"])

        let elsewhere = try Fixtures.directory()
        defer { try? FileManager.default.removeItem(at: elsewhere) }
        let printed = elsewhere.appendingPathComponent("printed")
        let status = try Fixtures.spawned(url.path, [], output: printed.path, errors: elsewhere.appendingPathComponent("said").path)
        #expect(status == 0)
        #expect(String(decoding: try Data(contentsOf: printed), as: UTF8.self) == "ran: é, ✓")
    }

    /// A program install cannot write fails the test in install's words, and nothing is written:
    /// here the folder it names is not there (CC-86).
    @Test func aStandInInstallCannotWriteFailsTheTestInInstallsWords() throws {
        let folder = try Fixtures.directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("missing").appendingPathComponent("stand-in")
        defer { #expect((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) == []) }
        try withKnownIssue {
            try Fixtures.executable("#!/bin/sh\n", at: url)
        } matching: { issue in
            let said = issue.comments.map(\.rawValue).joined(separator: "\n")
            return said.hasPrefix("install did not write \(url.path): ") && said.contains("No such file or directory")
        }
    }
}
