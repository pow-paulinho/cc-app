import Foundation
import Testing

@testable import TermHarnessKit

@Suite struct AttachOutputTests {
    @Test func theDumpIsRowsThenTheCursor() {
        let data = AttachOutput.screenDump(rows: ["$ herdr", "", "  ready \u{6F22}"], cursorRow: 2, cursorColumn: 9)
        #expect(String(decoding: data, as: UTF8.self) == "$ herdr\n\n  ready \u{6F22}\ncursor 2 9\n")
    }

    @Test func aRowNeverBreaksTheFormat() {
        let data = AttachOutput.screenDump(rows: ["a\nb"], cursorRow: 0, cursorColumn: 0)
        #expect(String(decoding: data, as: UTF8.self) == "a b\ncursor 0 0\n")
    }

    @Test func theReadyFileIsDecimalNanoseconds() {
        #expect(String(decoding: AttachOutput.readyFile(nanoseconds: 1_234_567_890_123), as: UTF8.self) == "1234567890123\n")
    }

    @Test func theClockMovesForward() {
        let first = AttachOutput.monotonicNanoseconds()
        let second = AttachOutput.monotonicNanoseconds()
        #expect(first > 0)
        #expect(second >= first)
    }

    @Test func writesWholeFiles() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("term-harness-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        try AttachOutput.writeAtomically(Data("one\n".utf8), to: path)
        try AttachOutput.writeAtomically(Data("two\n".utf8), to: path)
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "two\n")
    }

    @Test func resolvesTheProgramOnPath() {
        let executables: Set<String> = ["/opt/bin/herdr", "/usr/bin/env"]
        let isExecutable = { (path: String) in executables.contains(path) }
        #expect(AttachOutput.resolveExecutable("herdr", path: "/usr/bin::/opt/bin", isExecutable: isExecutable) == "/opt/bin/herdr")
        #expect(AttachOutput.resolveExecutable("/usr/bin/env", path: nil, isExecutable: isExecutable) == "/usr/bin/env")
        #expect(AttachOutput.resolveExecutable("./herdr", path: "/opt/bin", isExecutable: isExecutable) == nil)
        #expect(AttachOutput.resolveExecutable("missing", path: "/usr/bin:/opt/bin", isExecutable: isExecutable) == nil)
    }

    @Test func theEnvironmentSaysWhatTheViewIs() {
        let environment = AttachOutput.environment(from: ["PATH": "/usr/bin", "TERM": "dumb", "HOME": "/Users/x"])
        #expect(environment == ["COLORTERM=truecolor", "HOME=/Users/x", "PATH=/usr/bin", "TERM=xterm-256color"])
    }
}
