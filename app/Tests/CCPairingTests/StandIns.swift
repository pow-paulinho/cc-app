import Foundation
import Testing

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
    static func executable(_ contents: String, at url: URL) throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let bytes = folder.appendingPathComponent("bytes")
        try Data(contents.utf8).write(to: bytes)
        let install = Process()
        install.executableURL = URL(fileURLWithPath: "/usr/bin/install")
        install.arguments = ["-c", "-m", "755", bytes.path, url.path]
        install.environment = [:]
        let said = Pipe()
        install.standardOutput = FileHandle.nullDevice
        install.standardError = said
        try install.run()
        let words = String(decoding: said.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        install.waitUntilExit()
        try #require(
            install.terminationReason == .exit && install.terminationStatus == 0,
            "install did not write \(url.path): \(words)")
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

        let run = Process()
        run.executableURL = url
        run.environment = [:]
        let out = Pipe()
        run.standardOutput = out
        try run.run()
        let printed = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        run.waitUntilExit()
        #expect(run.terminationReason == .exit && run.terminationStatus == 0)
        #expect(printed == "ran: é, ✓")
    }
}
