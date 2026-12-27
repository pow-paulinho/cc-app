import CCDesign
import CCStudioModel
import SwiftUI

/// Names that hold a name a world may not use, touched by a letter, a digit or an underscore,
/// are other names; and members and labels that only look like what reaches.
struct Touching: View {
    let myProcess = 1
    let Processes = 2
    let process_ = 3
    let linkRow: LinkRow? = nil
    let forked = false
    let rewrite = "rewrite"
    let writer = "writer"
    let sessions = 0
    let exported = true
    let storeroom = ""
    let selector = 0
    let performance = 0.5
    let systemName = "star"

    var body: some View {
        NavigationStack {
            NavigationLink("Rooms", value: 1)
            Image(systemName: systemName)
                .font(.system(size: 12))
                .font(Font.system(.body))
        }
    }

    func grow(_ rows: inout [Int]) {
        rows.append(contentsOf: [1, 2])
        rows.insert(contentsOf: [0], at: 0)
        _ = rows.first(where: { $0 > performance })
        _ = value(for: "key")
    }

    func value(for key: String) -> Int { key.count }
}
