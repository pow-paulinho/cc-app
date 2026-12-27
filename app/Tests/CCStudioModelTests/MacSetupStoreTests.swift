import CCBoardView
import Foundation
import Testing

@testable import CCStudioModel

/// The sessions page's choices in the app's defaults (CC-57): each board's checkout under
/// `checkouts`, and the claude and the cycle a person chose under `claudePath` and `cyclePath`,
/// and the codex under `codexPath` (CC-65), keys the app owns, each written once a person chose
/// and gone once forgotten. Each test starts from defaults of its own, empty, and clears them as
/// it ends.
@Suite @MainActor struct MacSetupStoreTests {
    static let ccApp = BoardName(tenant: "pow", repo: "cc-app")!
    static let commitcycle = BoardName(tenant: "pow", repo: "commitcycle")!

    @Test func theChoicesAreKeptUnderTheAppsOwnKeysAndOnlyThere() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MacSetupStore(defaults: defaults)
        #expect(store.checkouts.isEmpty && store.chosen(.claude) == nil && store.chosen(.cycle) == nil)
        // Nothing is written before a person chooses.
        #expect((defaults.persistentDomain(forName: suite) ?? [:]).isEmpty)

        store.setCheckout("/Users/someone/code/cc-app", for: Self.ccApp)
        store.setCheckout("/Users/someone/code/commitcycle", for: Self.commitcycle)
        store.setChosen("/Users/someone/.local/bin/claude", for: .claude)
        store.setChosen("/opt/homebrew/bin/cycle", for: .cycle)
        #expect(
            defaults.dictionary(forKey: "checkouts") as? [String: String]
                == ["pow/cc-app": "/Users/someone/code/cc-app", "pow/commitcycle": "/Users/someone/code/commitcycle"])
        #expect(defaults.string(forKey: "claudePath") == "/Users/someone/.local/bin/claude")
        #expect(defaults.string(forKey: "cyclePath") == "/opt/homebrew/bin/cycle")
        let keys = Set((defaults.persistentDomain(forName: suite) ?? [:]).keys)
        #expect(keys == ["checkouts", "claudePath", "cyclePath"])
        #expect(keys.isSubset(of: AppDefaults.owned))

        // Read again, as at the next start.
        let again = MacSetupStore(defaults: defaults)
        #expect(again.checkouts == [Self.ccApp: "/Users/someone/code/cc-app", Self.commitcycle: "/Users/someone/code/commitcycle"])
        #expect(again.chosen(.claude) == "/Users/someone/.local/bin/claude" && again.chosen(.cycle) == "/opt/homebrew/bin/cycle")

        // Forgotten, each key goes.
        again.setCheckout(nil, for: Self.ccApp)
        again.setCheckout(nil, for: Self.commitcycle)
        again.setChosen(nil, for: .claude)
        again.setChosen(nil, for: .cycle)
        #expect((defaults.persistentDomain(forName: suite) ?? [:]).isEmpty)
    }

    @Test func aValueThatIsNotAnAbsolutePathOrABoardReadsAsNone() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["pow/cc-app": "code/cc-app", "not a board": "/Users/someone/x", "pow/commitcycle": "/Users/someone/code/commitcycle"], forKey: "checkouts")
        defaults.set("claude", forKey: "claudePath")
        defaults.set("/Users/someone/bin/cycle\n/etc/passwd", forKey: "cyclePath")
        let store = MacSetupStore(defaults: defaults)
        #expect(store.checkouts == [Self.commitcycle: "/Users/someone/code/commitcycle"])
        #expect(store.chosen(.claude) == nil && store.chosen(.cycle) == nil)
    }

    @Test func aStoreHeldInMemoryWritesNothing() throws {
        let store = MacSetupStore(holding: [Self.ccApp: "/Users/someone/code/cc-app"], programs: [.claude: "/x/claude"])
        store.setChosen("/y/cycle", for: .cycle)
        #expect(store.checkouts == [Self.ccApp: "/Users/someone/code/cc-app"])
        #expect(store.chosen(.claude) == "/x/claude" && store.chosen(.cycle) == "/y/cycle")
        #expect(MacSetupStore.key(for: .claude) == AppDefaults.claudePath && MacSetupStore.key(for: .cycle) == AppDefaults.cyclePath)
    }

    /// CC-65: the codex a person chose, under its own key, which the app owns; a value that is
    /// no absolute path reads as none, as claude's does.
    @Test func theCodexChosenIsKeptUnderItsOwnKeyAndOnlyThere() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(MacSetupStore.key(for: .codex) == AppDefaults.codexPath && AppDefaults.codexPath == "codexPath")
        let store = MacSetupStore(defaults: defaults)
        #expect(store.chosen(.codex) == nil)
        store.setChosen("/opt/homebrew/bin/codex", for: .codex)
        #expect(defaults.string(forKey: "codexPath") == "/opt/homebrew/bin/codex")
        let keys = Set((defaults.persistentDomain(forName: suite) ?? [:]).keys)
        #expect(keys == ["codexPath"] && keys.isSubset(of: AppDefaults.owned))
        #expect(MacSetupStore(defaults: defaults).chosen(.codex) == "/opt/homebrew/bin/codex")
        store.setChosen(nil, for: .codex)
        #expect((defaults.persistentDomain(forName: suite) ?? [:]).isEmpty)
        defaults.set("codex", forKey: "codexPath")
        #expect(MacSetupStore(defaults: defaults).chosen(.codex) == nil)
    }
}
