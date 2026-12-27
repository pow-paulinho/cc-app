import CCBoardView
import Foundation

/// How well something answers a query in ⌘K, best first, by the rules of the core's find
/// (core/src/board/find.ts, CC-24): its id is the query, or, for a query of digits only, a
/// task's number is; its title starts with the query; a word of its title does; or its title
/// holds the query, or a zone's or a plan's id does. Case and diacritics do not count.
///
/// The core's answer gives its matches in this order, not their ranks. ⌘K ranks the sessions it
/// finds in the Studio's state the same way (CC-69), and works out each of the core's matches'
/// rank again from its id and title, to set the sessions among them.
enum FindRank: Int, Comparable, Sendable {
    case exact, starts, word, anywhere

    static func < (a: FindRank, b: FindRank) -> Bool {
        a.rawValue < b.rawValue
    }

    // MARK: - Text as find compares it

    /// A query as the core compares it: one space for each run of spaces and control
    /// characters, trimmed, in lower case and without its diacritics. Empty for a query of
    /// spaces only, which lists what waits instead.
    static func fold(query: String) -> String {
        folded(query)
    }

    /// Text as the core compares it: one space for each run of spaces and control characters,
    /// as the core's reader makes them in what it holds, trimmed; in lower case, every
    /// diacritic left out: "cafe" finds "Café". Text in ASCII is only spaced and lowered.
    static func folded(_ text: String) -> String {
        var spaced = String.UnicodeScalarView()
        var inSpace = false
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace || scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value) {
                if !inSpace, !spaced.isEmpty { spaced.append(" ") }
                inSpace = true
            } else {
                spaced.append(scalar)
                inSpace = false
            }
        }
        if spaced.last == " " { spaced.removeLast() }
        let lower = String(spaced).lowercased()
        guard lower.unicodeScalars.contains(where: { !$0.isASCII }) else { return lower }
        let marks: Set<Unicode.GeneralCategory> = [.nonspacingMark, .spacingMark, .enclosingMark]
        let bare = lower.decomposedStringWithCanonicalMapping.unicodeScalars.filter { !marks.contains($0.properties.generalCategory) }
        return String(String.UnicodeScalarView(bare)).precomposedStringWithCanonicalMapping
    }

    // MARK: - Ranks

    /// How a folded title matches the folded query: it starts with it, a word of it does, which
    /// a character that is no letter or digit comes before, or it holds it. Nil when it does not.
    static func title(_ text: String, _ q: String) -> FindRank? {
        guard !q.isEmpty, var found = text.firstRange(of: q) else { return nil }
        if found.lowerBound == text.startIndex { return .starts }
        while true {
            let before = text[text.index(before: found.lowerBound)]
            if !isLetterOrDigit(before) { return .word }
            let next = text.index(after: found.lowerBound)
            guard let again = text[next...].firstRange(of: q) else { return .anywhere }
            found = again
        }
    }

    /// Whether an id is the query, case and diacritics aside; or, for a query of digits only,
    /// whether a task's id ends with its number, leading zeros aside: '24' is CC-24 and CC-024.
    static func isId(_ id: String, _ q: String, byNumber: Bool) -> Bool {
        if folded(id) == q { return true }
        guard byNumber, !q.isEmpty, q.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }) else { return false }
        guard let number = number(of: id) else { return false }
        return number == Self.number(of: q)
    }

    /// The rank the core gave one of its matches, worked out again from its id and title. Nil
    /// for an empty query, which lists rather than ranks, and for a match that does not answer
    /// the query as the app compares them.
    static func of(_ match: Find.Match, _ q: String) -> FindRank? {
        guard !q.isEmpty else { return nil }
        switch match.kind {
        case .task:
            if isId(match.id, q, byNumber: true) { return .exact }
            return title(folded(match.title), q)
        case .zone, .plan:
            if isId(match.id, q, byNumber: false) { return .exact }
            return title(folded(match.title), q) ?? (folded(match.id).contains(q) ? .anywhere : nil)
        case .request:
            // The core lists requests for an empty query only.
            return nil
        }
    }

    // MARK: - Parts

    /// The number an id ends with, without its leading zeros: "24" for CC-24 and CC-024. Nil
    /// for an id that does not end with a digit.
    static func number(of id: String) -> Substring? {
        let digits = id.reversed().prefix { ("0"..."9").contains($0) }
        guard !digits.isEmpty else { return nil }
        let number = Substring(digits.reversed())
        let start = number.firstIndex { $0 != "0" } ?? number.index(before: number.endIndex)
        return number[start...]
    }

    /// Whether a character is a letter or a digit: one that a word goes on through.
    static func isLetterOrDigit(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.last else { return false }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber,
            .otherNumber:
            return true
        default:
            return false
        }
    }
}
