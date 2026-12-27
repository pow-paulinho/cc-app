import Foundation
import SwiftTerm
import Testing

@testable import TermHarnessKit

@Suite struct ChecksTests {
    static func cell(_ text: String, _ width: Int) -> TerminalCellSnapshot {
        TerminalCellSnapshot(text: text, width: width, attribute: Attribute.empty)
    }

    static let wide = CellCase(name: "wide", category: .cjk, text: "\u{6F22}", cells: 2)

    @Test func aWideClusterInTwoCellsPasses() {
        let row = [Self.cell("\u{6F22}", 2), Self.cell("", 0), Self.cell("|", 1)]
        let result = CellCheck.judge(Self.wide, row: row, cursorColumn: 3)
        #expect(result.pass)
        #expect(result.actualCells == 2)
    }

    @Test func aWideClusterInOneCellFails() {
        let row = [Self.cell("\u{6F22}", 1), Self.cell("|", 1)]
        let result = CellCheck.judge(Self.wide, row: row, cursorColumn: 2)
        #expect(!result.pass)
        #expect(result.actualCells == 1)
        #expect(!result.wholeInFirstCell)
    }

    @Test func aClusterSplitOverCellsFails() {
        let flag = CellCase(name: "flag", category: .flag, text: "\u{1F1E7}\u{1F1F7}", cells: 2)
        let row = [Self.cell("\u{1F1E7}", 1), Self.cell("\u{1F1F7}", 1), Self.cell("|", 1)]
        let result = CellCheck.judge(flag, row: row, cursorColumn: 3)
        #expect(result.actualCells == 2)
        #expect(!result.pass)
    }

    @Test func theCursorMustFollowTheBar() {
        let row = [Self.cell("\u{6F22}", 2), Self.cell("", 0), Self.cell("|", 1)]
        #expect(!CellCheck.judge(Self.wide, row: row, cursorColumn: 4).pass)
    }

    @Test func theSampleCoversEveryCategory() {
        let categories = Set(CellCase.sample.map(\.category))
        #expect(categories == Set(CellCase.Category.allCases))
        // One grapheme cluster each, so the bar's column is the cluster's width.
        #expect(CellCase.sample.allSatisfy { $0.text.count == 1 })
        #expect(CellCase.sample.allSatisfy { [1, 2].contains($0.cells) })
        #expect(Set(CellCase.sample.map(\.name)).count == CellCase.sample.count)
    }

    @Test func readsADecrpmReply() {
        let replies = Array("\u{1B}[?1;2c\u{1B}[?2026;2$y\u{1B}[?2027;0$y".utf8)
        #expect(ModeReport.state(forPrivateMode: 2026, in: replies) == 2)
        #expect(ModeReport.state(forPrivateMode: 2027, in: replies) == 0)
        #expect(ModeReport.state(forPrivateMode: 1049, in: replies) == nil)
        #expect(ModeReport.query(privateMode: 2026) == Array("\u{1B}[?2026$p".utf8))
        #expect(ModeReport.stateName(4) == "permanently reset")
    }

    @Test func judgesTheSynchronizedOutputAnswers() {
        #expect(EngineChecks.judgeSynchronizedOutput([2, 1, 2]))
        #expect(EngineChecks.judgeSynchronizedOutput([4, 3, 4]))
        #expect(!EngineChecks.judgeSynchronizedOutput([0, 0, 0]))
        #expect(!EngineChecks.judgeSynchronizedOutput([2, 2, 2]))
        #expect(!EngineChecks.judgeSynchronizedOutput([2, nil, 2]))
        #expect(!EngineChecks.judgeSynchronizedOutput([2, 1]))
    }

    @Test func readsSgrMouseReports() {
        let bytes = Array("x\u{1B}[<0;5;3M\u{1B}[<0;5;3m\u{1B}[<64;12;40M\u{1B}[<1;2M".utf8)
        #expect(
            MouseReport.reports(in: bytes) == [
                MouseReport.Report(button: 0, column: 5, row: 3, press: true),
                MouseReport.Report(button: 0, column: 5, row: 3, press: false),
                MouseReport.Report(button: 64, column: 12, row: 40, press: true),
            ])
    }

    @Test func turnsOnTheRecordingsMouseModes() {
        #expect(MouseReport.modesToSet(recorded: []) == [1000, 1006])
        #expect(MouseReport.modesToSet(recorded: [1002, 1006]) == [1002, 1006])
        #expect(MouseReport.modesToSet(recorded: [1003, 1015]) == [1003, 1006])
        #expect(MouseReport.setModes([1000, 1006]) == Array("\u{1B}[?1000h\u{1B}[?1006h".utf8))
    }
}
