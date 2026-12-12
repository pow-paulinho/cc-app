import Foundation
import Testing
@testable import CCStudioModel

/// The board's name a person types, the Keychain item each key is, and what the console
/// calls this Mac.
@Suite struct BoardNameTests {
    @Test(arguments: [
        ("pow/cc-app", "pow/cc-app"),
        ("  Pow/CC-App \n", "pow/cc-app"),
        ("acme/web.site_2", "acme/web.site_2"),
        ("9/x", "9/x"),
    ])
    func aNameAsTheBoardWritesItIsABoard(_ text: String, _ name: String) throws {
        let board = try #require(BoardName(text))
        #expect("\(board)" == name)
    }

    @Test(arguments: [
        "", "pow", "pow/", "/cc-app", "pow/cc-app/extra", "pow cc-app", "-pow/cc-app", "pow/.cc", "pow/cc app",
        "mcp/cc-app", "pair/cc-app", "https://dash.commitcycle.com/pow/cc-app", "pöw/cc-app",
        String(repeating: "a", count: 64) + "/cc-app",
    ])
    func anythingElseIsNot(_ text: String) {
        #expect(BoardName(text) == nil, "\(text)")
    }

    @Test func boardsSortByTheirNames() throws {
        let names = ["pow/commitcycle", "acme/web", "pow/cc-app"].compactMap { BoardName($0) }
        #expect(names.sorted().map(\.description) == ["acme/web", "pow/cc-app", "pow/commitcycle"])
    }
}

@Suite struct KeyEntryTests {
    let board = BoardName(tenant: "pow", repo: "cc-app")!

    @Test func eachKeyIsAnItemNamedForItsBoardAndItsPlace() {
        #expect(KeyEntry(board: board, base: "https://dash.commitcycle.com").account == "pow/cc-app")
        #expect(KeyEntry(board: board, generation: 1, base: "x").account == "pow/cc-app#previous")
        #expect(KeyEntry(board: board, generation: 2, base: "x").account == "pow/cc-app#previous-2")
        for generation in [0, 1, 2, 3, 4, 999, KeyEntry.maxGeneration] {
            let entry = KeyEntry(board: board, generation: generation, base: "https://dash.commitcycle.com")
            #expect(KeyEntry(account: entry.account, base: entry.base) == entry)
        }
    }

    // Past #previous-1000 is a name the app never writes: a place that high would overflow
    // the next one, after the board handed over a key.
    @Test(arguments: [
        "pow", "pow/cc-app#", "pow/cc-app#previous-1", "pow/cc-app#previous-02", "pow/cc-app#old", "POW/cc-app",
        "pow/cc-app#previous-1001", "pow/cc-app#previous-9223372036854775807", "pow/cc-app#previous-99999999999999999999",
    ])
    func aNameTheAppNeverWritesIsNoKeyOfItsOwn(_ account: String) {
        #expect(KeyEntry(account: account, base: "https://dash.commitcycle.com") == nil)
    }
}

@Suite struct MachineLabelTests {
    let date = Date(timeIntervalSince1970: 1_796_000_000)  // 2026-11-30 00:53 in UTC
    let utc = TimeZone(identifier: "UTC")!

    @Test func theLabelIsTheModelAndTheDay() {
        #expect(MachineLabel.make(model: "Mac15,6", date: date, timeZone: utc) == "CC for Mac · Mac15,6 · 2026-11-30")
    }

    @Test func aModelOfOtherCharactersKeepsOnlyItsOwn() {
        #expect(MachineLabel.make(model: "Mac15,6\n<script>", date: date, timeZone: utc) == "CC for Mac · Mac15,6script · 2026-11-30")
        #expect(MachineLabel.make(model: "  ", date: date, timeZone: utc) == "CC for Mac · Mac · 2026-11-30")
        let long = MachineLabel.make(model: String(repeating: "M", count: 200), date: date, timeZone: utc)
        #expect(long.count <= MachineLabel.maximumLength)
        #expect(long.hasPrefix("CC for Mac · MMMM"))
    }

    /// The label is made of the model and the date only: never this computer's name or
    /// its user's, whatever the model.
    @Test func theLabelHoldsNoComputerOrUserName() {
        let names = [ProcessInfo.processInfo.hostName, NSUserName(), NSFullUserName()]
            .flatMap { $0.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) }
            .filter { $0.count >= 3 && !["Mac", "for", "localhost", "local"].contains($0) }
        for model in ["Mac15,6", "MacBookPro18,3", "Mac14,2"] {
            let label = MachineLabel.make(model: model, date: Date())
            #expect(label.hasPrefix("CC for Mac · \(model) · "))
            for name in names {
                #expect(!label.localizedCaseInsensitiveContains(name), "\(label) holds \(name)")
            }
        }
    }
}
