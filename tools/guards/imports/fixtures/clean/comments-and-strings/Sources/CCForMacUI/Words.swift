import SwiftUI

// A type named only in comments, strings and regex literals is not named: CCIcon here is
// text, so this file needs no `import CCTokens`.

// CCIcon, in a line comment.
/// CCIcon, in a doc comment, as ``CCIcon``.
/* CCIcon, in a block comment /* nested: CCIcon */ and still a comment: CCIcon */
let line = "CCIcon"
let escaped = "a quote \" then CCIcon \\"
let raw = #"CCIcon with a "quote" inside"#
let rawLookalike = #"\(CCIcon.close) is text in a raw string"#
let block = """
    CCIcon, in a multi-line string, "quoted" and \"""escaped\"""
    """
let rawBlock = #"""
    CCIcon and """ inside
    """#
let interpolated = "\("CCIcon") is a string inside an interpolation"
let nested = "outer \("inner \("CCIcon")")"
let regex = #/CCIcon/#
#if CCIcon
#warning("CCIcon, in a warning")
#endif
