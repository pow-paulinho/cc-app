import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// A board's checkout through the real core (CC-57), in real checkouts made with /usr/bin/git:
/// the setting refuses, in words, a folder inside a checkout, a checkout of another board and a
/// folder in no checkout, and keeps the one the core takes in the app's defaults, under
/// `checkouts` and no other key.
@MainActor @Suite(.serialized) struct SessionsRealCoreTests {
    static let ccApp = BoardName(tenant: "pow", repo: "cc-app")!

    /// git, run as the core runs it: by its path, with none of this machine's settings.
    static func git(_ folder: URL, _ arguments: String...) throws {
        let git = Process()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = ["-c", "user.name=Test", "-c", "user.email=test@example.invalid"] + arguments
        git.environment = [
            "PATH": "/usr/bin:/bin", "HOME": "/var/empty", "LC_ALL": "C", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
        ]
        git.currentDirectoryURL = folder
        git.standardOutput = FileHandle.nullDevice
        git.standardError = FileHandle.nullDevice
        try git.run()
        git.waitUntilExit()
        guard git.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
    }

    /// A repository on main whose .zones/board.json names `board`.
    static func checkout(_ folder: URL, naming board: String) throws -> URL {
        let zones = folder.appendingPathComponent(".zones", isDirectory: true)
        try FileManager.default.createDirectory(at: zones, withIntermediateDirectories: true)
        let parts = board.split(separator: "/")
        try Data(#"{"api_url": "https://dash.commitcycle.com", "tenant": "\#(parts[0])", "repo": "\#(parts[1])"}"#.utf8)
            .write(to: zones.appendingPathComponent("board.json"))
        try git(folder, "init", "-q", "-b", "main")
        try git(folder, "add", ".")
        try git(folder, "commit", "-q", "-m", "first")
        return folder
    }

    /// The path with every link on the way resolved, as git names a checkout.
    static func real(_ url: URL) -> String {
        guard let resolved = realpath(url.path, nil) else { return url.path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    @Test(.enabled(if: Fixtures.realCore != nil, "set CC_CORE_BIN to the compiled core"))
    func theCheckoutSettingRefusesInWordsWhatTheCoreRefusesAndKeepsWhatItTakes() async throws {
        let root = try Fixtures.directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let ccApp = try Self.checkout(root.appendingPathComponent("cc-app"), naming: "pow/cc-app")
        let commitcycle = try Self.checkout(root.appendingPathComponent("commitcycle"), naming: "pow/commitcycle")
        let inside = ccApp.appendingPathComponent("app/Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        let plain = root.appendingPathComponent("plain", isDirectory: true)
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)

        let core = CoreProcess(executable: try #require(Fixtures.realCore), appEnvironment: ["HOME": root.path])
        try core.start()
        defer { core.stop() }
        _ = try await core.hello(timeout: .seconds(20))
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let link = SessionsLink(core: core, store: MacSetupStore(defaults: defaults), files: ProgramFiles { _ in .notThere }, home: root.path)
        let board = Self.ccApp

        func refusal(_ folder: URL) async throws -> String {
            await link.choose(.checkout(board), path: folder.path)
            return SessionsPresenter.refusalWords(try #require(link.setup.refusals[.checkout(board)], "\(folder.path) was taken"))
        }
        let top = Self.real(ccApp)
        #expect(try await refusal(inside) == "\(inside.path) is inside the checkout \(top), not its top folder. Choose \(top).")
        #expect(
            try await refusal(commitcycle)
                == "\(commitcycle.path) is a checkout of pow/commitcycle, not of pow/cc-app: its .zones/board.json names pow/commitcycle.")
        #expect(try await refusal(plain) == "\(plain.path) is not a git checkout. Choose the top folder of a checkout of pow/cc-app.")
        #expect(try await refusal(root.appendingPathComponent("gone")) == "\(root.appendingPathComponent("gone").path) is not a folder. Choose the top folder of a checkout of pow/cc-app.")
        #expect(link.setup.checkouts.isEmpty)
        #expect(defaults.object(forKey: AppDefaults.checkouts) == nil)

        await link.choose(.checkout(board), path: ccApp.path)
        #expect(link.setup.checkouts == [board: top])
        #expect(link.setup.refusals[.checkout(board)] == nil)
        #expect(defaults.dictionary(forKey: AppDefaults.checkouts) as? [String: String] == ["pow/cc-app": top])
        #expect(Set((defaults.persistentDomain(forName: suite) ?? [:]).keys) == [AppDefaults.checkouts])
        #expect(AppDefaults.owned.contains(AppDefaults.checkouts))
    }
}
