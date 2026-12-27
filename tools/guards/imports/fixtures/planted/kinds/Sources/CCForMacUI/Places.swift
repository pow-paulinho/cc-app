// The places a type is named in.
struct Dial {
    @CCClamped var level: Double = 0 // expect: CCClamped import CCTokens
    func check() throws(CCError) {} // expect: CCError import CCTokens
    func any(_ value: Any) -> Bool { value is CCIcon } // expect: CCIcon import CCTokens
    func cast(_ value: Any) -> Bool { value as? CCPoint != nil } // expect: CCPoint import CCTokens
    func some() -> some CCThemed { fatalError() } // expect: CCThemed import CCTokens
    let table: [CCIcon: Int] = [:] // expect: CCIcon import CCTokens
    let keyPath = \CCIcon.rawValue // expect: CCIcon import CCTokens
}

extension CCIcon {} // expect: CCIcon import CCTokens
