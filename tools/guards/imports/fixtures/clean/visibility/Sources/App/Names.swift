import SwiftUI

// Row, Room and Helper are not types App can see from Model: these are other types, and
// SwiftUI's View and Text are not the package's to check.
struct Row: View {
    var body: some View { Text("row") }
}

let room: Room? = nil
let helper: Helper? = nil
