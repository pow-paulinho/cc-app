import Foundation
import Testing

@testable import TermHarnessKit

@Suite struct OutputScannerTests {
    func summary(_ chunks: [String]) -> OutputScanner.Summary {
        var scanner = OutputScanner()
        for chunk in chunks { scanner.scan(Array(chunk.utf8)) }
        return scanner.summary
    }

    @Test func countsWhatTheRenderersDo() {
        let result = summary([
            "line\n", "\u{1B}[?1049h", "\u{1B}[?2026h", "frame", "\u{1B}[?2026l",
            "\u{1B}[?2026$p", "\u{1B}[?1000;1006h", "\u{1B}[3J", "\u{1B}c", "two\nlines\n",
        ])
        #expect(result.lineFeeds == 3)
        #expect(result.alternateScreenEntries == 1)
        #expect(result.enteredAlternateScreen)
        #expect(result.synchronizedUpdateBegins == 1)
        #expect(result.synchronizedUpdateEnds == 1)
        #expect(result.synchronizedOutputQueries == 1)
        #expect(result.mouseModesSet == [1000, 1006])
        #expect(result.scrollbackErases == 1)
        #expect(result.fullResets == 1)
    }

    @Test func followsASequenceSplitAcrossRecords() {
        let result = summary(["\u{1B}", "[?10", "49", "h", "\u{1B}[", "3", "J"])
        #expect(result.alternateScreenEntries == 1)
        #expect(result.scrollbackErases == 1)
    }

    @Test func leavingTheAlternateScreenIsNotEnteringIt() {
        let result = summary(["\u{1B}[?1049l", "\u{1B}[2J", "\u{1B}[J"])
        #expect(!result.enteredAlternateScreen)
        #expect(result.scrollbackErases == 0)
    }

    @Test func aModeSetTwiceIsListedOnce() {
        let result = summary(["\u{1B}[?1006h", "\u{1B}[?1002;1006h", "\u{1B}[?25h"])
        #expect(result.mouseModesSet == [1002, 1006])
    }

    @Test func scansARecordingsOutputOnly() throws {
        let recording = try ScriptRecording(
            data: ScriptRecording.encode([
                (.output, 1, Array("\u{1B}[?1049h".utf8)),
                (.input, 2, Array("\u{1B}[3J".utf8)),
            ]))
        let result = recording.scanOutput()
        #expect(result.enteredAlternateScreen)
        #expect(result.scrollbackErases == 0)
        #expect(result.outputBytes == 8)
    }
}
