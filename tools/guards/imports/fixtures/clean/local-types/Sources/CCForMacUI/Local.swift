// A type declared in a scope is that scope's own: in a function, in a closure, nested in a
// type and in its extensions, and a protocol's associated type.
func draw() -> String {
    struct CCIcon {
        let name: String
    }
    let icon = CCIcon(name: "close")
    return icon.name
}

func closure() -> Int {
    let make = { () -> Int in
        typealias CCIcon = Int
        let value: CCIcon = 1
        return value
    }
    return make()
}

struct Card {
    enum CCIcon {
        case local
    }

    let icon: CCIcon = .local
}

extension Card {
    var other: CCIcon { .local }
}

protocol Themed {
    associatedtype CCPoint
    func at() -> CCPoint
}

extension Themed {
    func again() -> CCPoint { at() }
}
