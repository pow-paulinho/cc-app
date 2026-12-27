import AppKit
import SwiftUI

extension CCTextStyle {
    /// How far one character of the style carries the next, in points: its face's zero, then the
    /// style's tracking. In a monospaced style, font-mono's, every character carries as far, so
    /// that words set so many characters apart line up in a grid's columns (CC-63).
    @MainActor public var advance: CGFloat {
        let zero = NSAttributedString(string: "0", attributes: [.font: nsFont])
        return zero.size().width + tracking
    }
}
