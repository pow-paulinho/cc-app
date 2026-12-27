func first<CCIcon>(_ items: [CCIcon]) -> CCIcon? { items.first }
let afterFunction = CCIcon.close // expect: CCIcon import CCTokens

struct Box<CCPoint> {
    let value: CCPoint
}
let afterType: CCPoint? = nil // expect: CCPoint import CCTokens

protocol Maker {
    func make<CCIcon>() -> CCIcon
    func icon() -> CCIcon // expect: CCIcon import CCTokens
}

func draw() {
    struct CCIcon {}
    _ = CCIcon()
}
let afterLocal = CCIcon.close // expect: CCIcon import CCTokens

struct Card {
    enum CCIcon {
        case local
    }
}

struct Other {
    let icon: CCIcon // expect: CCIcon import CCTokens
}

extension Other {
    var more: CCIcon { .close } // expect: CCIcon import CCTokens
}
