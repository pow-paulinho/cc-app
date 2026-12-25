import Foundation
import Testing

@testable import TermHarnessKit

@Suite struct OptionsTests {
    @Test func replayWithEveryOption() throws {
        let command = try CommandLineParser.parse([
            "replay", "/tmp/s.rec", "--speed", "max", "--max-gap", "0.5", "--cols", "120", "--rows", "40",
            "--scrollback", "250000", "--renderer", "classic", "--min-lines", "100000", "--out", "r.json",
        ])
        var expected = ReplayOptions(recording: "/tmp/s.rec", out: "r.json")
        expected.speed = .max
        expected.maxGap = 0.5
        expected.cols = 120
        expected.rows = 40
        expected.scrollback = 250_000
        expected.renderer = .classic
        expected.minLines = 100_000
        #expect(command == .replay(expected))
    }

    @Test func replayDefaults() throws {
        guard case .replay(let options) = try CommandLineParser.parse(["replay", "s.rec", "--out", "r.json"]) else {
            Issue.record("not a replay")
            return
        }
        #expect(options.speed == .recorded)
        #expect(options.maxGap == 1.0)
        #expect(options.scrollback == 200_000)
        #expect(options.cols == nil && options.rows == nil && options.renderer == nil && options.minLines == nil)
    }

    @Test func replayRefusals() {
        let cases: [[String]] = [
            ["replay", "s.rec"],
            ["replay", "--out", "r.json"],
            ["replay", "s.rec", "--out", "r.json", "--speed", "fast"],
            ["replay", "s.rec", "--out", "r.json", "--cols", "80"],
            ["replay", "s.rec", "--out", "r.json", "--cols", "0", "--rows", "10"],
            ["replay", "s.rec", "--out", "r.json", "--renderer", "metal"],
            ["replay", "s.rec", "t.rec", "--out", "r.json"],
            ["replay", "s.rec", "--out"],
            ["replay", "s.rec", "--out", "r.json", "--metal"],
            ["replay", "s.rec", "--out", "r.json", "--max-gap", "-1"],
        ]
        for arguments in cases {
            #expect(throws: UsageError.self, "\(arguments)") { try CommandLineParser.parse(arguments) }
        }
    }

    /// CC-8 runs attach with these exact options, the program's arguments after --command.
    @Test func attachAsCC8RunsIt() throws {
        let command = try CommandLineParser.parse([
            "attach", "--command", "herdr", "--session", "a b", "-v", "--dump-screen", "/tmp/d.txt", "--ready-file",
            "/tmp/r", "--cols", "100", "--rows", "30",
        ])
        var expected = AttachOptions(
            command: "herdr", arguments: ["--session", "a b", "-v"], dumpScreen: "/tmp/d.txt", readyFile: "/tmp/r")
        expected.cols = 100
        expected.rows = 30
        #expect(command == .attach(expected))
    }

    @Test func attachOptionsMayComeFirst() throws {
        let command = try CommandLineParser.parse([
            "attach", "--ready-file", "r", "--dump-screen", "d", "--command", "/bin/echo", "hi",
        ])
        let expected = AttachOptions(command: "/bin/echo", arguments: ["hi"], dumpScreen: "d", readyFile: "r")
        #expect(command == .attach(expected))
        guard case .attach(let options) = command else { return }
        #expect(options.cols == 120 && options.rows == 40)
    }

    @Test func attachRefusals() {
        let cases: [[String]] = [
            ["attach", "--dump-screen", "d", "--ready-file", "r"],
            ["attach", "--command", "--dump-screen", "d", "--ready-file", "r"],
            ["attach", "--command", "x", "--ready-file", "r"],
            ["attach", "--command", "x", "--dump-screen", "d"],
            ["attach", "stray", "--command", "x", "--dump-screen", "d", "--ready-file", "r"],
            ["attach", "--command", "x", "--dump-screen", "d", "--ready-file", "r", "--rows", "-3"],
        ]
        for arguments in cases {
            #expect(throws: UsageError.self, "\(arguments)") { try CommandLineParser.parse(arguments) }
        }
    }

    @Test func theOtherSubcommands() throws {
        #expect(try CommandLineParser.parse(["inspect", "s.rec"]) == .inspect(recording: "s.rec"))
        #expect(try CommandLineParser.parse(["engine-checks"]) == .engineChecks(out: nil))
        #expect(try CommandLineParser.parse(["engine-checks", "--out", "e.json"]) == .engineChecks(out: "e.json"))
        #expect(try CommandLineParser.parse(["--help"]) == .help)
        #expect(throws: UsageError.self) { try CommandLineParser.parse([]) }
        #expect(throws: UsageError.self) { try CommandLineParser.parse(["draw"]) }
        #expect(throws: UsageError.self) { try CommandLineParser.parse(["inspect"]) }
    }
}
