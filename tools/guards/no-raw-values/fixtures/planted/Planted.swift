// One planted case of each kind the guard fails on, one per line. guard.test.ts checks
// that the guard finds each of them, on its line, and nothing else.
import SwiftUI

struct Planted: View {
    @State private var open = false
    private let fade = Animation.easeOut(duration: 0.2)

    var body: some View {
        VStack {
            Text("CC").foregroundStyle(Color(red: 0.41, green: 0.24, blue: 1))
            Text("CC").font(.system(size: 13))
            Text("CC").padding(12)
            Text("CC").background(RoundedRectangle(cornerRadius: 6))
            Text("CC").shadow(radius: 4)
            Text("CC").animation(nil, value: open)
            Text("CC").foregroundStyle(CCColor.textMeta)
            Text("CC").padding(CCSpace.space4) // no-raw-values:
        }
    }
}
