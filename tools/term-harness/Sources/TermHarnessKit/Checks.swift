import Foundation
import SwiftTerm

/// The fixed sample of the classic renderer's cell criterion: CJK, emoji with VS16, ZWJ
/// sequences, flags and combining marks, each one grapheme cluster, with the cells it is
/// expected to take.
///
/// "Expected" is what Claude Code's layout assumes. Its renderer measures text with the
/// string-width rules: an East Asian Wide or Fullwidth character takes two cells, a
/// fully-qualified emoji takes two whatever its sequence (VS16, ZWJ, skin tone, a pair of
/// regional indicators), and a combining mark takes none, riding on its base. A terminal
/// that gives a cluster any other width puts every later character of the row where the
/// program did not think it was.
public struct CellCase: Sendable, Codable, Equatable {
    public enum Category: String, Sendable, Codable, CaseIterable {
        case cjk
        case emojiWithVS16
        case zwjSequence
        case flag
        case combiningMarks
    }

    public var name: String
    public var category: Category
    public var text: String
    public var cells: Int

    public var scalars: String {
        text.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")
    }

    public static let sample: [CellCase] = [
        CellCase(name: "CJK ideograph 漢", category: .cjk, text: "\u{6F22}", cells: 2),
        CellCase(name: "CJK ideograph 語", category: .cjk, text: "\u{8A9E}", cells: 2),
        CellCase(name: "Hiragana あ", category: .cjk, text: "\u{3042}", cells: 2),
        CellCase(name: "Hangul syllable 한", category: .cjk, text: "\u{D55C}", cells: 2),
        CellCase(name: "Red heart with VS16", category: .emojiWithVS16, text: "\u{2764}\u{FE0F}", cells: 2),
        CellCase(name: "Smiling face with VS16", category: .emojiWithVS16, text: "\u{263A}\u{FE0F}", cells: 2),
        CellCase(name: "Check mark with VS16", category: .emojiWithVS16, text: "\u{2714}\u{FE0F}", cells: 2),
        CellCase(
            name: "Family: man, woman, girl, boy", category: .zwjSequence,
            text: "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}", cells: 2),
        CellCase(
            name: "Woman technologist, medium skin tone", category: .zwjSequence,
            text: "\u{1F469}\u{1F3FD}\u{200D}\u{1F4BB}", cells: 2),
        CellCase(name: "Rainbow flag", category: .zwjSequence, text: "\u{1F3F3}\u{FE0F}\u{200D}\u{1F308}", cells: 2),
        CellCase(name: "Flag of Brazil", category: .flag, text: "\u{1F1E7}\u{1F1F7}", cells: 2),
        CellCase(name: "Flag of Japan", category: .flag, text: "\u{1F1EF}\u{1F1F5}", cells: 2),
        CellCase(name: "e with combining acute", category: .combiningMarks, text: "e\u{0301}", cells: 1),
        CellCase(name: "n with combining tilde", category: .combiningMarks, text: "n\u{0303}", cells: 1),
        CellCase(name: "a with two combining marks", category: .combiningMarks, text: "a\u{0308}\u{0301}", cells: 1),
    ]

    /// What the check writes for this case: clear the screen, home the cursor, the cluster,
    /// then a bar that shows where the terminal put the next character.
    public var probeBytes: [UInt8] { Array("\u{1B}[2J\u{1B}[H\(text)|".utf8) }
}

public struct CellResult: Sendable, Codable, Equatable {
    public var name: String
    public var category: CellCase.Category
    public var scalars: String
    public var expectedCells: Int
    /// The column the bar landed in: the cells the terminal gave the cluster.
    public var actualCells: Int?
    /// Whether the cluster's first cell holds the whole cluster and the cell's width is the
    /// expected one: a cluster split over cells takes the right room and still draws wrong.
    public var wholeInFirstCell: Bool
    public var cursorColumn: Int
    public var pass: Bool
}

public enum CellCheck {
    /// Judges one case from the row the probe wrote and the cursor after it.
    public static func judge(_ cellCase: CellCase, row: [TerminalCellSnapshot], cursorColumn: Int) -> CellResult {
        let bar = row.firstIndex { $0.text == "|" }
        let first = row.first
        let whole = first.map { $0.text == cellCase.text && $0.width == cellCase.cells } ?? false
        let continuationOK: Bool
        if cellCase.cells == 2, row.count > 1 {
            continuationOK = row[1].width == 0
        } else {
            continuationOK = true
        }
        let pass = bar == cellCase.cells && whole && continuationOK && cursorColumn == cellCase.cells + 1
        return CellResult(
            name: cellCase.name, category: cellCase.category, scalars: cellCase.scalars,
            expectedCells: cellCase.cells, actualCells: bar, wholeInFirstCell: whole && continuationOK,
            cursorColumn: cursorColumn, pass: pass)
    }
}

/// DECRQM, the request for a mode's state, and DECRPM, its reply.
public enum ModeReport {
    /// `CSI ? <mode> $ p`.
    public static func query(privateMode mode: Int) -> [UInt8] { Array("\u{1B}[?\(mode)$p".utf8) }

    /// The states DECRPM can report: 0 not recognized, 1 set, 2 reset, 3 permanently set,
    /// 4 permanently reset.
    public static func stateName(_ state: Int) -> String {
        switch state {
        case 0: return "not recognized"
        case 1: return "set"
        case 2: return "reset"
        case 3: return "permanently set"
        case 4: return "permanently reset"
        default: return "unknown (\(state))"
        }
    }

    /// Finds `CSI ? <mode> ; <state> $ y` in what the terminal sent back, and returns the
    /// state, or nil when there is no reply for that mode.
    public static func state(forPrivateMode mode: Int, in replies: [UInt8]) -> Int? {
        let text = String(decoding: replies, as: UTF8.self)
        let prefix = "\u{1B}[?\(mode);"
        var searchFrom = text.startIndex
        while let start = text.range(of: prefix, range: searchFrom..<text.endIndex) {
            let rest = text[start.upperBound...]
            if let end = rest.range(of: "$y") {
                if let state = Int(rest[rest.startIndex..<end.lowerBound]) { return state }
            }
            searchFrom = start.upperBound
        }
        return nil
    }
}

/// SGR mouse reports, `CSI < b ; x ; y M` for a press and `... m` for a release.
public enum MouseReport {
    public struct Report: Sendable, Codable, Equatable {
        public var button: Int
        /// One-based, as the protocol counts.
        public var column: Int
        public var row: Int
        public var press: Bool

        public init(button: Int, column: Int, row: Int, press: Bool) {
            self.button = button
            self.column = column
            self.row = row
            self.press = press
        }
    }

    /// The SGR reports in what the terminal sent, in order.
    public static func reports(in bytes: [UInt8]) -> [Report] {
        let text = String(decoding: bytes, as: UTF8.self)
        var reports: [Report] = []
        var index = text.startIndex
        while let start = text.range(of: "\u{1B}[<", range: index..<text.endIndex) {
            var cursor = start.upperBound
            var fields: [Int] = []
            var current = ""
            var final: Character?
            while cursor < text.endIndex {
                let character = text[cursor]
                if character.isNumber {
                    current.append(character)
                } else if character == ";" {
                    fields.append(Int(current) ?? -1)
                    current = ""
                } else {
                    if character == "M" || character == "m" { final = character }
                    break
                }
                cursor = text.index(after: cursor)
            }
            if let final, let last = Int(current), fields.count == 2 {
                reports.append(Report(button: fields[0], column: fields[1], row: last, press: final == "M"))
            }
            index = cursor < text.endIndex ? text.index(after: cursor) : text.endIndex
        }
        return reports
    }

    /// The modes the check turns on: the mouse modes the recording itself turned on, or
    /// button tracking with SGR reports when it turned on none.
    public static func modesToSet(recorded: [Int]) -> [Int] {
        var modes = recorded.filter { [1000, 1002, 1003].contains($0) }
        if modes.isEmpty { modes = [1000] }
        return modes + [1006]
    }

    public static func setModes(_ modes: [Int]) -> [UInt8] {
        Array(modes.map { "\u{1B}[?\($0)h" }.joined().utf8)
    }
}
