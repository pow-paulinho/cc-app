import Foundation
import Testing

@testable import TermHarnessKit

@Suite struct SidecarTests {
    static let classicSummary = OutputScanner.Summary()
    static var fullscreenSummary: OutputScanner.Summary {
        var summary = OutputScanner.Summary()
        summary.alternateScreenEntries = 1
        return summary
    }

    @Test func readsWhatRecordShWrites() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("term-harness-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let recording = directory.appendingPathComponent("classic.rec").path
        #expect(try RecordingSidecar.load(for: recording) == nil)
        // The same keys record.sh writes with jq.
        let json = """
            {"renderer":"classic","cols":120,"rows":40,"recordedAt":"2026-12-25T10:00:00Z",
             "claudeCodeVersion":"2.1.0 (Claude Code)","macOSVersion":"26.2","term":"xterm-256color",
             "termProgram":"Apple_Terminal"}
            """
        try Data(json.utf8).write(to: URL(fileURLWithPath: RecordingSidecar.path(for: recording)))
        let sidecar = try #require(try RecordingSidecar.load(for: recording))
        #expect(sidecar.renderer == .classic)
        #expect(sidecar.cols == 120 && sidecar.rows == 40)
        #expect(sidecar.claudeCodeVersion == "2.1.0 (Claude Code)")
    }

    @Test func aBrokenNoteIsAnError() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("term-harness-\(UUID().uuidString).rec").path
        try Data("{\"renderer\":\"classic\"}".utf8).write(to: URL(fileURLWithPath: RecordingSidecar.path(for: path)))
        defer { try? FileManager.default.removeItem(atPath: RecordingSidecar.path(for: path)) }
        #expect(throws: (any Error).self) { try RecordingSidecar.load(for: path) }
    }

    @Test func theNoteGivesRendererAndSize() throws {
        let sidecar = RecordingSidecar(renderer: .fullscreen, cols: 100, rows: 30)
        let plan = try ReplayPlan.make(
            options: ReplayOptions(recording: "f.rec", out: "r.json"), sidecar: sidecar, summary: Self.fullscreenSummary)
        #expect(plan.renderer == .fullscreen && plan.cols == 100 && plan.rows == 30)
        #expect(plan.notes.isEmpty)
    }

    @Test func optionsOverrideTheNoteAndSaySo() throws {
        var options = ReplayOptions(recording: "f.rec", out: "r.json")
        options.cols = 80
        options.rows = 24
        options.renderer = .fullscreen
        let plan = try ReplayPlan.make(
            options: options, sidecar: RecordingSidecar(renderer: .classic, cols: 100, rows: 30),
            summary: Self.classicSummary)
        #expect(plan.renderer == .fullscreen)
        #expect(plan.rendererFromBytes == .classic)
        #expect(plan.notes.count == 2)
    }

    @Test func withoutANoteTheOptionsMustSay() {
        #expect(throws: UsageError.self) {
            try ReplayPlan.make(
                options: ReplayOptions(recording: "f.rec", out: "r.json"), sidecar: nil, summary: Self.classicSummary)
        }
        var options = ReplayOptions(recording: "f.rec", out: "r.json")
        options.renderer = .classic
        #expect(throws: UsageError.self) { try ReplayPlan.make(options: options, sidecar: nil, summary: Self.classicSummary) }
    }
}

extension RecordingSidecar {
    init(renderer: ClaudeRenderer, cols: Int, rows: Int) {
        self.init(
            renderer: renderer, cols: cols, rows: rows, recordedAt: nil, claudeCodeVersion: nil, macOSVersion: nil,
            term: nil, termProgram: nil)
    }
}
