// What the guard lets through. A number in a comment is no value: padding 12, radius 6.
import CCDesign
import SwiftUI

struct Clean: View {
    @State private var count = 0

    var body: some View {
        VStack(spacing: CCSpace.space2) {
            Text("padding: 12, cornerRadius: 6, #693DFF, night") // the string is copy, not code
            Text("CC \(count) of 2")
                .ccTextStyle(.body)
                .padding(CCSpace.space4)
                .padding(.horizontal)
                .background(CCColor.bgSolid, in: RoundedRectangle(cornerRadius: CCRadius.radiusMd))
                .ccAnimation(.easeOut, .durFast, value: count)
            Spacer(minLength: 0)
            Text("CC").padding(3) // no-raw-values: the system's own inset for this control, measured
            /* A block comment, /* nested */, with .padding(8) in it. */
            Text(#"A raw "string" with .padding(8) in it"#)
        }
        .frame(width: 320)
    }
}
