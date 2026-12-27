import Foundation
import SwiftTerm

/// The cell, DECRQM and mouse checks against SwiftTerm's headless `Terminal`: the same
/// engine the AppKit view draws, with nothing drawn. On the Mac the replay runs the same
/// checks through the view itself; here they run anywhere, Linux included, so the checks
/// are tested before a Mac runs them.
public final class EngineChecks {
    /// Keeps what the terminal sends back to the program it thinks is running.
    final class Replies: TerminalDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var bytes: [UInt8] = []

        func send(source: Terminal, data: ArraySlice<UInt8>) {
            lock.withLock { bytes.append(contentsOf: data) }
        }

        func take() -> [UInt8] {
            lock.withLock {
                defer { bytes.removeAll() }
                return bytes
            }
        }
    }

    private let replies = Replies()
    public let terminal: Terminal

    public init(cols: Int = 40, rows: Int = 10) {
        terminal = Terminal(delegate: replies, options: TerminalOptions(cols: cols, rows: rows, scrollback: 100))
    }

    public func feed(_ bytes: [UInt8]) {
        terminal.terminalLock.withLock { terminal.feed(byteArray: bytes) }
    }

    public func takeReplies() -> [UInt8] { replies.take() }

    /// The live screen's row under the cursor, and the cursor's column.
    public func cursorRow() -> (cells: [TerminalCellSnapshot], column: Int) {
        let snapshot = terminal.contentSnapshot(region: .history(maximumScrollbackRows: 0))
        let index = snapshot.cursorRow - snapshot.capturedRange.lowerBound
        let row = snapshot.rows.indices.contains(index) ? snapshot.rows[index].cells : []
        return (row, snapshot.cursorColumn)
    }

    public func cells() -> [CellResult] {
        CellCase.sample.map { cellCase in
            feed(cellCase.probeBytes)
            let (row, column) = cursorRow()
            return CellCheck.judge(cellCase, row: row, cursorColumn: column)
        }
    }

    public struct ModeQuery: Sendable, Codable, Equatable {
        /// The state reported with synchronized output off, then on, then off again.
        public var states: [Int?]
        public var pass: Bool
    }

    /// Asks for mode 2026 three times: as the terminal starts, after DECSET 2026, after
    /// DECRST 2026. The check passes when every query is answered with a recognized state
    /// and the answers follow the mode: reset (or permanently so), set, reset.
    public func synchronizedOutputQuery() -> ModeQuery {
        var states: [Int?] = []
        for prefix in ["", "\u{1B}[?2026h", "\u{1B}[?2026l"] {
            feed(Array(prefix.utf8) + ModeReport.query(privateMode: 2026))
            states.append(ModeReport.state(forPrivateMode: 2026, in: takeReplies()))
        }
        return ModeQuery(states: states, pass: Self.judgeSynchronizedOutput(states))
    }

    public static func judgeSynchronizedOutput(_ states: [Int?]) -> Bool {
        guard states.count == 3, let first = states[0], let second = states[1], let third = states[2] else {
            return false
        }
        let off: Set<Int> = [2, 4]
        let on: Set<Int> = [1, 3]
        return off.contains(first) && on.contains(second) && off.contains(third)
    }

    public struct MouseResult: Sendable, Codable, Equatable {
        public var modes: [Int]
        public var expected: [MouseReport.Report]
        public var reports: [MouseReport.Report]
        public var pass: Bool
    }

    /// Turns the modes on, then reports a press and a release of the left button and a
    /// wheel-up at column 5, row 3 (one-based), as SwiftTerm's view does for a click there.
    public func mouse(recordedModes: [Int]) -> MouseResult {
        let modes = MouseReport.modesToSet(recorded: recordedModes)
        feed(Array("\u{1B}c".utf8) + MouseReport.setModes(modes))
        _ = takeReplies()
        terminal.terminalLock.withLock {
            let press = terminal.encodeButton(button: 0, release: false, shift: false, meta: false, control: false)
            terminal.sendEvent(buttonFlags: press, x: 4, y: 2)
            let release = terminal.encodeButton(button: 0, release: true, shift: false, meta: false, control: false)
            terminal.sendEvent(buttonFlags: release, x: 4, y: 2)
            let wheel = terminal.encodeButton(button: 4, release: false, shift: false, meta: false, control: false)
            terminal.sendEvent(buttonFlags: wheel, x: 4, y: 2)
        }
        let reports = MouseReport.reports(in: takeReplies())
        let expected = [
            MouseReport.Report(button: 0, column: 5, row: 3, press: true),
            MouseReport.Report(button: 0, column: 5, row: 3, press: false),
            MouseReport.Report(button: 64, column: 5, row: 3, press: true),
        ]
        return MouseResult(modes: modes, expected: expected, reports: reports, pass: reports == expected)
    }
}
