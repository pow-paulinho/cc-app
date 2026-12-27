import Foundation
import SwiftTerm
import Testing

@testable import TermHarnessKit

/// The checks against SwiftTerm's own engine, headless. These are SwiftTerm's real answers on
/// this machine; the Mac's replay runs the same checks through the AppKit view.
@Suite struct EngineChecksTests {
    @Test func everyCellCaseTakesItsExpectedCells() {
        let results = EngineChecks().cells()
        #expect(results.count == CellCase.sample.count)
        for result in results {
            #expect(result.pass, "\(result.name) (\(result.scalars)): \(result.actualCells.map(String.init) ?? "no bar") cells, cursor \(result.cursorColumn)")
        }
    }

    @Test func synchronizedOutputQueryIsAnswered() {
        let query = EngineChecks().synchronizedOutputQuery()
        #expect(query.pass, "answers: \(query.states)")
    }

    @Test func mouseReportsAClickAndAWheel() {
        let result = EngineChecks().mouse(recordedModes: [1002, 1006])
        #expect(result.modes == [1002, 1006])
        #expect(result.pass, "reports: \(result.reports)")
    }

    @Test func noMouseReportWithoutAMode() {
        let checks = EngineChecks()
        checks.feed(Array("\u{1B}c".utf8))
        _ = checks.takeReplies()
        checks.terminal.terminalLock.withLock {
            let press = checks.terminal.encodeButton(button: 0, release: false, shift: false, meta: false, control: false)
            checks.terminal.sendEvent(buttonFlags: press, x: 4, y: 2)
        }
        #expect(MouseReport.reports(in: checks.takeReplies()).isEmpty)
    }

    @Test func theReportHoldsAllThree() throws {
        let report = EngineCheckReport()
        #expect(report.pass)
        let json = String(decoding: try report.harnessJSON(), as: UTF8.self)
        #expect(json.contains("\"synchronizedOutput\""))
        #expect(json.hasSuffix("}\n"))
    }
}
