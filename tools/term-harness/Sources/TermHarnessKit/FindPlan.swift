import Foundation

/// The find criterion's literal, planted before the replay so it is the oldest line.
///
/// Before the first byte of the recording the harness writes two lines: the target, a
/// literal no recording holds, then an anchor, another one. A screenful of empty lines
/// follows, which scrolls both into the scrollback, where a clear-screen from Claude Code
/// cannot reach them. After the replay the harness finds the anchor, which selects the
/// second-oldest line, and then times findNext for the target. SwiftTerm's findNext starts
/// from the selection, reads every later line and only then wraps to the top, so the target
/// is the last line it reads: the longest way findNext can go to a match in the oldest line.
/// Without the anchor, findNext would start at the oldest line and find the target at once.
public struct FindPlan: Sendable, Equatable {
    public var target: String
    public var anchor: String

    public init(target: String, anchor: String) {
        self.target = target
        self.anchor = anchor
    }

    /// Two literals from 128 random bits each.
    public static func random() -> FindPlan {
        func token() -> String {
            var generator = SystemRandomNumberGenerator()
            return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &generator)) }.joined()
        }
        return FindPlan(target: "term-harness-oldest-\(token())", anchor: "term-harness-anchor-\(token())")
    }

    /// What the harness writes before the recording, for a screen of `rows` rows.
    public func preamble(rows: Int) -> [UInt8] {
        Array(("\(target)\r\n\(anchor)\r\n" + String(repeating: "\r\n", count: max(rows, 1))).utf8)
    }

    /// Whether the row read back as the oldest line is the planted one.
    public func isOldestLine(_ text: String) -> Bool { text.contains(target) }
}
