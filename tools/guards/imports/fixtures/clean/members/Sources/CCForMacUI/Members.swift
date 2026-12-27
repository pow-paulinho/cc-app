// A name after a dot is a member, and a declaration's name, a label or a parameter's name is
// not a type.
struct Holder {
    let CCIcon = 1
    static let CCPoint = 2
    func CCShape() -> Int { 3 }
}

enum Shape {
    case CCIcon
    case CCPoint(Int)
}

let holder: Holder? = Holder()
let member = holder!.CCIcon
let optional = holder?.CCIcon
let staticMember = Holder.CCPoint
let call = Holder().CCShape()
let implicit: Shape = .CCIcon
let qualified = Shape.CCPoint(1)
let keyPath = \Holder.CCIcon

func labelled(CCIcon: Int, label CCPoint: Int) -> Int {
    0
}

let labels = labelled(CCIcon: 1, label: 2)
let tuple = (CCIcon: 1, CCPoint: 2)
let element = tuple.CCIcon
let multiline = holder?
    .CCIcon
