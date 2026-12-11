// The motion helper may animate: the guard lets `.animation(` and `withAnimation` through
// in CCDesign/Motion.swift, and nowhere else.
import SwiftUI

func perform(_ animation: Animation?, _ change: () -> Void) {
    withAnimation(animation, change)
}

extension View {
    func animated(_ animation: Animation?, value: Int) -> some View {
        self.animation(animation, value: value)
    }
}
