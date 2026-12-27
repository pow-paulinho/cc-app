import Foundation
import Testing
@testable import CCStudioModel

/// The onboarding's copy: one strings file, holding a word for every key the views ask for
/// and no other, and none of the words that would say this version does what it does not.
@Suite struct OnboardingCopyTests {
    /// The file, read as the app reads it.
    func file() throws -> OnboardingCopy {
        let url = try #require(OnboardingCopy.file, "Onboarding.strings is not among CCStudioModel's resources")
        return try OnboardingCopy(contentsOf: url)
    }

    @Test func theFileHoldsAWordForEveryKeyTheViewsAskForAndNoOther() throws {
        let copy = try file()
        let asked = Set(OnboardingText.allCases.map(\.rawValue))
        let held = Set(copy.words.keys)
        #expect(asked.subtracting(held).isEmpty, "keys the views ask for that the file lacks: \(asked.subtracting(held).sorted())")
        #expect(held.subtracting(asked).isEmpty, "keys in the file no view asks for: \(held.subtracting(asked).sorted())")
        #expect(copy.isComplete)
        #expect(OnboardingCopy.shared == copy, "the copy the app shows is the file's")
        for text in OnboardingText.allCases {
            #expect(!copy[text].trimmingCharacters(in: .whitespaces).isEmpty, "\(text.rawValue) is empty")
        }
    }

    @Test func noWordSaysThisVersionDoesWhatItDoesNot() throws {
        let copy = try file()
        let found = copy.forbiddenWords.map { "\($0.key): \($0.word)" }
        #expect(found.isEmpty, "\(found)")
        #expect(OnboardingCopy.forbidden == ["Connected", "Guarded", "Installed", "Watch", "Approve", "Sign in", "CommitCycle"])
    }

    /// Each word is found where it stands as a word, in any case, and only there: this app
    /// "never approves", and that is said.
    @Test func theCheckFindsEachWordAsAWholeWordInAnyCase() {
        let planted = OnboardingCopy(words: [
            "a": "Connected to your board.", "b": "Guarded", "c": "Installed.", "d": "Watch this", "e": "Approve it",
            "f": "Sign in first", "g": "CommitCycle's console", "h": "(Watch)", "i": "connected",
            "j": "sign in", "k": "COMMITCYCLE",
        ])
        #expect(planted.forbiddenWords.map(\.key) == ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k"])
        let allowed = OnboardingCopy(words: [
            "a": "This app never approves, denies, starts or closes anything.", "b": "Watches",
            "c": "Unwatch", "d": "Approved", "e": "Reinstalled", "f": "CC for Mac",
        ])
        #expect(allowed.forbiddenWords.isEmpty, "\(allowed.forbiddenWords.map(\.key))")
    }

    @Test func theCopySaysWhatTheTaskAsks() throws {
        let copy = try file()
        #expect(copy[.welcomeTitle] == "Your agents work. You hold the keys.")
        #expect(OnboardingText.cycle.map { copy[$0] } == ["Task", "Gate", "Grant", "Hand-in", "Close"])
        #expect(copy[.pairKeychain] == "The keys are kept in your Keychain. This app reads with them, and sends only what you confirm.")
        #expect(copy[.footerPairFirst] == "Pair a board to continue")
        #expect(copy[.footerOpen] == "Open CC")
        #expect(copy[.decisionsGrant].contains("up to 8 hours"))
        #expect(copy[.decisionsAsk].contains("a reason and an alternative"))
        // CC-41: decisions are made in the app, behind Touch ID, and none opens the console: an
        // access request as the paired Mac on a board with one member (CC-29), or as the person
        // signed in on any other (CC-37). CC-68: the welcome says what this version does, this
        // Mac's agent sessions against their tasks among it.
        #expect(
            copy[.welcomeLede]
                == "This version shows what each paired board holds, and this Mac's agent sessions with the tasks they work on. You make decisions in it, each after Touch ID or your Mac's password.")
        #expect(
            copy[.decisionsConfirm]
                == "You make decisions in CC, one at a time, each after Touch ID or your Mac's password. Nothing is sent before.")
        #expect(
            copy[.decisionsNever]
                == "This Mac's key answers an access request on a board with one member. On any other, you answer it as yourself, signed in to CC on this Mac.")
        for key in [OnboardingText.welcomeLede, .decisionsConfirm, .decisionsNever] {
            #expect(!copy[key].contains("console"), "\(key)")
        }
        #expect(copy[.menuSetUp] == "Set up CC for Mac…")
        // CC-77: CC's menu offers the appearance no more; Settings' General tab does.
        #expect(!OnboardingText.allCases.map(\.rawValue).contains("menu.appearance"))
        // The three choices carry the names the appearance always had.
        for appearance in Appearance.allCases {
            #expect(copy[OnboardingText.label(of: appearance)] == appearance.label)
        }
        #expect(copy.step(.pair) == "Step 2 of 6")
        // CC-68: the tools, the repositories and the world, each in a few plain words.
        #expect(copy[.toolsTitle] == "Tools" && copy[.repositoriesTitle] == "Repositories")
        #expect(copy[.worldTitle] == "Pick a world" && copy[.appearanceTitle] == "Appearance")
        // CC-77: Settings' Tools tab chooses them too.
        #expect(
            copy[.toolsLater]
                == "None is needed to continue. You can choose them later in Settings, under Tools, or on any board's Agent sessions page.")
        // CC-65: codex, between claude and cycle, and claude's cost, now Claude Code's alone.
        #expect(copy[.toolsCodex] == "Starts a task's session in Codex.")
        #expect(copy[.toolsCodexWithout] == "Without it, CC starts no Codex session, and still lists those that run.")
        #expect(
            copy[.toolsClaudeWithout] == "Without it, CC starts no Claude Code session, and lists only those whose hooks tell it of them.")
        // CC-77: the appearance is changed later in Settings, no longer in CC's menu.
        #expect(copy[.worldLater] == "Change the world later in the Studio's sidebar, and the appearance in Settings, under General.")
        // The worlds carry the names the Studio's switcher gives them.
        for world in World.allCases {
            #expect(copy[OnboardingText.label(of: world)] == world.name)
        }
    }

    /// CC-68: this version has this Mac's agent sessions and four worlds, so no word may say
    /// either is missing, as the welcome's list and the appearance step's line did.
    @Test func noWordSaysSessionsOrWorldsAreNotInThisVersion() throws {
        let copy = try file()
        let missing = ["not in this version", "not yet", "only world", "other than studio", "coming", "later version", "soon"]
        for (key, word) in copy.words {
            for phrase in missing {
                #expect(!word.lowercased().contains(phrase), "\(key): \(word)")
            }
        }
        #expect(OnboardingText.allCases.allSatisfy { !$0.rawValue.hasPrefix("welcome.notYet") && $0.rawValue != "appearance.world" })
    }

    @Test func everyWordIsPlainCopy() throws {
        let copy = try file()
        for (key, word) in copy.words {
            #expect(!word.contains("!"), "\(key): no exclamation marks")
            #expect(word == word.trimmingCharacters(in: .whitespacesAndNewlines), "\(key)")
        }
    }

    @Test func aMissingWordShowsItsKey() {
        let empty = OnboardingCopy(words: [:])
        #expect(empty[.welcomeTitle] == "welcome.title")
        #expect(!empty.isComplete)
    }

    @Test func aFileOfAnythingButKeysAndWordsIsRefused() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = folder.appendingPathComponent("List.strings")
        try Data("( \"a\", \"b\" )".utf8).write(to: list)
        #expect(throws: OnboardingCopy.CopyError.self) { try OnboardingCopy(contentsOf: list) }
        let words = folder.appendingPathComponent("Words.strings")
        try Data("/* A comment. */\n\"a\" = \"Step %1$d of %2$d\";\n\"b\" = \"Set up CC for Mac…\";\n".utf8).write(to: words)
        #expect(try OnboardingCopy(contentsOf: words).words == ["a": "Step %1$d of %2$d", "b": "Set up CC for Mac…"])
    }
}
