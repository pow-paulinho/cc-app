import AppKit
import CCDesign
import SwiftUI

/// ⌘K's panel. It names CCIcon, which CCTokens declares, and imports CCDesign, which only
/// uses CCTokens: CCDesign's own imports are not this file's.
public enum CCFindPage {
    static let margin = CCSpace.space6
}

struct FindRowButton: View {
    let icon: CCIcon // expect: CCIcon import CCTokens

    var body: some View {
        CCIconView(icon)
    }

    static func icon(_ name: String) -> CCIcon { // expect: CCIcon import CCTokens
        .search01
    }
}
