import Foundation
import SwiftTerm
import Testing

@testable import TermHarnessKit

@Suite struct FindPlanTests {
    @Test func literalsAreFreshEachRun() {
        let first = FindPlan.random()
        let second = FindPlan.random()
        #expect(first.target != second.target)
        #expect(first.target != first.anchor)
        #expect(first.target.count == "term-harness-oldest-".count + 32)
        #expect(first.isOldestLine("  \(first.target)  "))
        #expect(!first.isOldestLine(first.anchor))
    }

    /// The preamble leaves the target in the oldest row and the anchor in the next, both in
    /// the scrollback once the screen has scrolled, and clearing the screen does not reach them.
    @Test func thePreamblePutsTheTargetFirst() {
        let plan = FindPlan(target: "target-literal", anchor: "anchor-literal")
        let checks = EngineChecks(cols: 30, rows: 5)
        checks.feed(plan.preamble(rows: 5))
        checks.feed(Array("\u{1B}[2J\u{1B}[Hscreen\r\n".utf8))
        let snapshot = checks.terminal.contentSnapshot(region: .rows(0..<2), buffer: .normal)
        #expect(snapshot.rows.map(\.absoluteRow) == [0, 1])
        #expect(snapshot.rows.map(\.text) == ["target-literal", "anchor-literal"])
        #expect(snapshot.liveTopRow >= 2)
    }
}
