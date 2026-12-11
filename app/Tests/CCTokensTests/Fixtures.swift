import CCTokens
import Foundation

/// The repository's root: this file is app/Tests/CCTokensTests/Fixtures.swift.
let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

func contents(_ path: String) throws -> Data {
    try Data(contentsOf: repository.appendingPathComponent(path))
}

func decode<Value: Decodable>(_ type: Value.Type, from path: String) throws -> Value {
    try JSONDecoder().decode(type, from: contents(path))
}

/// A key read from the file, whatever it is.
struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }

    init(_ string: String) {
        stringValue = string
    }

    init(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue: Int) {
        nil
    }
}

/// vendor/design-system/tokens.json, read with no help from the generator.
struct TokensFile: Decodable {
    struct Entry: Decodable {
        let name: String
        let value: String
        let dark: String?
    }

    struct Theme: Decodable {
        let id: String
        let selector: String
    }

    struct Font: Decodable {
        let family: String
        let weight: Int
        let file: String
    }

    struct Style: Decodable {
        let `class`: String
        let size: String
        let lineHeight: String
        let weight: String
        let tracking: String?
        let transform: String?
        let color: String?
        let family: String?
    }

    static let metadata: Set = ["name", "version", "meta"]
    static let collections: Set = ["themes", "fonts", "typeStyles"]

    let keys: [String]
    let themes: [Theme]
    let fonts: [Font]
    let typeStyles: [Style]
    /// The token groups, in no particular order: JSONDecoder does not keep the file's.
    let groups: [(name: String, entries: [Entry])]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        keys = container.allKeys.map(\.stringValue)
        themes = try container.decode([Theme].self, forKey: AnyKey("themes"))
        fonts = try container.decode([Font].self, forKey: AnyKey("fonts"))
        typeStyles = try container.decode([Style].self, forKey: AnyKey("typeStyles"))
        let names = keys.filter { !Self.metadata.contains($0) && !Self.collections.contains($0) }
        groups = try names.map { ($0, try container.decode([Entry].self, forKey: AnyKey($0))) }
    }

    static func read() throws -> TokensFile {
        try decode(TokensFile.self, from: "vendor/design-system/tokens.json")
    }

    var entries: [(group: String, entry: Entry)] {
        groups.flatMap { group in group.entries.map { (group.name, $0) } }
    }

    func entry(_ name: String) -> Entry? {
        entries.first { $0.entry.name == name }?.entry
    }
}

/// tools/tokens/skip.json.
struct SkipFile: Decodable {
    struct Skip: Decodable {
        let group: String?
        let token: String?
        let typeStyle: String?
        let theme: String?
        let font: String?
        let reason: String
    }

    let skip: [Skip]

    static func read() throws -> SkipFile {
        try decode(SkipFile.self, from: "tools/tokens/skip.json")
    }

    var tokens: Set<String> { Set(skip.compactMap(\.token)) }
    var groups: Set<String> { Set(skip.compactMap(\.group)) }
    var typeStyles: Set<String> { Set(skip.compactMap(\.typeStyle)) }
    var themes: Set<String> { Set(skip.compactMap(\.theme)) }
    var fonts: Set<String> { Set(skip.compactMap(\.font)) }
}

/// A token's value of any kind, to hold the generated ones and the ones read from
/// tokens.json side by side.
enum TokenValue: Equatable, CustomStringConvertible {
    case color(CCRGBA)
    case gradient(CCLinearGradient)
    case length(Double)
    case number(Double)
    case duration(Double)
    case easing(CCCubicBezier)
    case shadow([CCShadowLayer])
    case family([String])

    var description: String {
        switch self {
        case .color(let color): "color \(color)"
        case .gradient(let gradient): "gradient \(gradient)"
        case .length(let length): "length \(length)"
        case .number(let number): "number \(number)"
        case .duration(let seconds): "duration \(seconds)s"
        case .easing(let curve): "easing \(curve)"
        case .shadow(let layers): "shadow \(layers)"
        case .family(let names): "family \(names)"
        }
    }
}

/// Every generated token by its name in tokens.json, whatever its kind.
struct GeneratedToken {
    let group: CCTokenGroup
    let light: TokenValue
    let dark: TokenValue

    func value(_ theme: CCTheme) -> TokenValue {
        theme == .light ? light : dark
    }

    static let all: [String: GeneratedToken] = {
        var all: [String: GeneratedToken] = [:]
        func add<Value>(_ name: String, _ group: CCTokenGroup, _ value: CCThemed<Value>, _ wrap: (Value) -> TokenValue) {
            precondition(all[name] == nil, "\(name) is generated twice")
            all[name] = GeneratedToken(group: group, light: wrap(value.light), dark: wrap(value.dark))
        }
        for token in CCColorToken.allCases { add(token.rawValue, token.group, token.value, TokenValue.color) }
        for token in CCGradientToken.allCases { add(token.rawValue, token.group, token.value, TokenValue.gradient) }
        for token in CCLengthToken.allCases { add(token.rawValue, token.group, token.value, TokenValue.length) }
        for token in CCNumberToken.allCases { add(token.rawValue, token.group, token.value, TokenValue.number) }
        for token in CCDurationToken.allCases { add(token.rawValue, token.group, token.value, TokenValue.duration) }
        for token in CCEasingToken.allCases { add(token.rawValue, token.group, token.value, TokenValue.easing) }
        for token in CCShadowToken.allCases { add(token.rawValue, token.group, token.value, TokenValue.shadow) }
        for token in CCFontFamilyToken.allCases { add(token.rawValue, token.group, token.value, TokenValue.family) }
        return all
    }()
}
