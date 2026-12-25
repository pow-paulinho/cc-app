// A generic parameter named as a type is the declaration's own, through its body.
struct Box<CCIcon> {
    let value: CCIcon
}

extension Box {
    // The type's parameter, from an extension of it.
    var again: CCIcon { value }
}

extension Box where CCIcon: Equatable {
    // And in an extension's where clause.
    func same(_ other: CCIcon) -> Bool { value == other }
}

func first<CCIcon: Equatable>(_ items: [CCIcon]) -> CCIcon? {
    items.first
}

func pair<CCIcon, CCPoint>(_ a: CCIcon, _ b: CCPoint) -> (CCIcon, CCPoint) where CCIcon: Hashable {
    (a, b)
}

func pack<each CCIcon>(_ values: repeat each CCIcon) {}

typealias Pairs<CCIcon> = [(CCIcon, CCIcon)]

enum Either<CCIcon, CCPoint> {
    case left(CCIcon)
    case right(CCPoint)
}

final class Holder<CCIcon> {
    init<CCPoint>(_ point: CCPoint, _ value: CCIcon) {}

    subscript<CCPoint>(key: CCPoint) -> CCIcon? { nil }
}

protocol Maker {
    func make<CCIcon>() -> CCIcon
}

actor Store<CCIcon> {
    var items: [CCIcon] = []
}
