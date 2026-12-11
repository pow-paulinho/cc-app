import CCTokens
import Foundation
import Testing

/// tools/tokens/pairs.json: a colour on a stack of grounds, and what it is used for there.
/// Every pair is measured in both themes.
struct ContrastPair: Decodable, CustomStringConvertible {
    /// The only fields a pair may have: one the test does not know cannot change what it measures.
    static let fields: Set = ["color", "on", "use", "note"]

    let color: String
    let on: [String]
    let use: String
    let note: String?

    var description: String { "\(color) on \(on.joined(separator: " + ")) as \(use)" }
}

struct PairsFile: Decodable {
    let pairs: [ContrastPair]

    static func read() throws -> PairsFile {
        try decode(PairsFile.self, from: "tools/tokens/pairs.json")
    }
}

/// The colours the README says to keep from anything a person must read (Accessibility):
/// they pass only where a pair says its text is large or not essential.
let restrictedColors: Set<CCColorToken> = [.textTertiary, .textMuted]

/// What is wrong with a pair, in one theme: nothing, when the list is empty.
func problems(_ pair: ContrastPair, in theme: CCTheme) -> [String] {
    guard let color = CCColorToken(rawValue: pair.color) else { return ["\(pair): \(pair.color) is no colour token"] }
    guard let use = CCContrast.Use(rawValue: pair.use) else { return ["\(pair): \(pair.use) is no use"] }
    let grounds = pair.on.compactMap(CCColorToken.init(rawValue:))
    guard grounds.count == pair.on.count, !grounds.isEmpty else { return ["\(pair): a ground is no colour token"] }
    var problems: [String] = []
    if use == .nonEssential, (pair.note ?? "").isEmpty {
        problems.append("\(pair): a non-essential pair needs a note saying why")
    }
    if restrictedColors.contains(color), use != .large, use != .nonEssential {
        problems.append("\(pair): \(pair.color) is only for large or non-essential text")
    }
    guard let ground = CCContrast.flatten(grounds.map { $0.value[theme] }) else {
        return problems + ["\(pair) in \(theme): the bottom ground is not opaque"]
    }
    let ratio = CCContrast.ratio(color.value[theme], on: ground)
    if let minimum = use.minimum, ratio < minimum {
        problems.append("\(pair) in \(theme): \(rounded(ratio)):1, under the \(minimum):1 it needs")
    }
    return problems
}

func rounded(_ ratio: Double) -> Double {
    (ratio * 100).rounded() / 100
}

@Suite struct ContrastTests {
    @Test func everyPairMeetsItsMinimum() throws {
        let pairs = try PairsFile.read().pairs
        #expect(!pairs.isEmpty)
        for pair in pairs {
            for theme in CCTheme.allCases {
                for problem in problems(pair, in: theme) {
                    Issue.record(Comment(rawValue: problem))
                }
            }
        }
    }

    /// A pair holds only the fields above, so none can narrow what is measured.
    @Test func everyPairHoldsOnlyTheFieldsTheTestReads() throws {
        let file = try #require(try JSONSerialization.jsonObject(with: contents("tools/tokens/pairs.json")) as? [String: Any])
        let pairs = try #require(file["pairs"] as? [[String: Any]])
        #expect(!pairs.isEmpty)
        for (index, pair) in pairs.enumerated() {
            let unknown = Set(pair.keys).subtracting(ContrastPair.fields)
            #expect(unknown.isEmpty, "pair \(index) has fields the test does not read: \(unknown.sorted())")
        }
    }

    /// The gate fails a pair under its minimum, and a restricted colour used as body text,
    /// even in a theme where it would measure enough.
    @Test func plantedPairsFail() {
        let tertiaryAsBody = ContrastPair(color: "text-tertiary", on: ["canvas", "bg"], use: "body", note: nil)
        #expect(problems(tertiaryAsBody, in: .light).contains { $0.contains("under the 4.5:1") })
        #expect(problems(tertiaryAsBody, in: .dark).contains { $0.contains("only for large or non-essential") })
        let mutedAsIcon = ContrastPair(color: "text-muted", on: ["bg-solid"], use: "icon", note: nil)
        #expect(!problems(mutedAsIcon, in: .dark).isEmpty)
        let borderAsFocus = ContrastPair(color: "border", on: ["canvas"], use: "focus", note: nil)
        #expect(problems(borderAsFocus, in: .light).contains { $0.contains("under the 3.0:1") })
        let primaryAsText = ContrastPair(color: "primary", on: ["canvas", "bg"], use: "body", note: nil)
        #expect(problems(primaryAsText, in: .dark).contains { $0.contains("under the 4.5:1") })
        let unexplained = ContrastPair(color: "text-muted", on: ["bg-solid"], use: "non-essential", note: nil)
        #expect(problems(unexplained, in: .light).contains { $0.contains("needs a note") })
        let floating = ContrastPair(color: "text-primary", on: ["bg"], use: "body", note: nil)
        #expect(problems(floating, in: .dark).contains { $0.contains("not opaque") })
    }

    /// The function measures what the README measured (Accessibility), to its one decimal.
    @Test func measuresWhatTheReadmeMeasured() throws {
        let panel = try #require(CCContrast.flatten([CCColorToken.canvas.value.dark, CCColorToken.bg.value.dark]))
        #expect(panel == CCRGBA(red: 0x11, green: 0x11, blue: 0x11, alpha: 1))
        let white = CCColorToken.bg.value.light
        let canvas = CCColorToken.canvas.value.light
        let cases: [(CCRGBA, CCRGBA, Double)] = [
            (CCColorToken.textPrimary.value.light, white, 17.9),
            (CCColorToken.textPrimary.value.light, canvas, 17.2),
            (CCColorToken.textSecondary.value.light, white, 9.3),
            (CCColorToken.textTertiary.value.light, white, 4.4),
            (CCColorToken.textTertiary.value.light, canvas, 4.2),
            (CCColorToken.textMuted.value.light, white, 3.9),
            (CCColorToken.primaryText.value.light, white, 7.2),
            (CCColorToken.danger.value.light, white, 5.7),
            (CCColorToken.textPrimary.value.dark, CCColorToken.canvas.value.dark, 19.0),
            (CCColorToken.textPrimary.value.dark, panel, 18.1),
            (CCColorToken.textTertiary.value.dark, panel, 9.9),
            (CCColorToken.primaryText.value.dark, panel, 5.9),
            (CCColorToken.primary.value.dark, CCColorToken.canvas.value.dark, 3.5),
            (CCColorToken.primary.value.dark, panel, 3.3),
        ]
        for (foreground, background, measured) in cases {
            let ratio = CCContrast.ratio(foreground, on: background)
            #expect((ratio * 10).rounded() / 10 == measured, "\(foreground) on \(background): \(ratio)")
        }
    }

    @Test func luminanceRunsFromBlackToWhite() {
        let black = CCRGBA(red: 0, green: 0, blue: 0, alpha: 1)
        let white = CCRGBA(red: 255, green: 255, blue: 255, alpha: 1)
        #expect(CCContrast.luminance(black) == 0)
        #expect(CCContrast.luminance(white) == 1)
        #expect(CCContrast.ratio(white, on: black) == 21)
        #expect(CCContrast.ratio(black, on: black) == 1)
        // A translucent foreground is composited over its ground before it is measured.
        let halfWhite = CCRGBA(red: 255, green: 255, blue: 255, alpha: 0.5)
        #expect(CCContrast.composite(halfWhite, over: black) == CCRGBA(red: 128, green: 128, blue: 128, alpha: 1))
        #expect(CCContrast.flatten([halfWhite]) == nil)
    }
}
