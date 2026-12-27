import Foundation

/// Every word of the onboarding, by its key in Onboarding.strings: the window's, its four
/// steps' and its footer's, and the items of CC's menu that open it again and set the
/// appearance. The views ask ``OnboardingCopy`` for a word with one of these, and with
/// nothing else, so every key a view asks for is a case here, and a test holds the file to
/// exactly these keys.
public enum OnboardingText: String, CaseIterable, Sendable {
    // The window, and CC's menu.
    case windowTitle = "window.title"
    case menuSetUp = "menu.setUp"
    case menuAppearance = "menu.appearance"

    // The footer of every step.
    case footerStep = "footer.step"
    case footerBack = "footer.back"
    case footerContinue = "footer.continue"
    case footerOpen = "footer.open"
    case footerPairFirst = "footer.pairFirst"

    // Step 1: welcome.
    case welcomeTitle = "welcome.title"
    case welcomeLede = "welcome.lede"
    case welcomeCycle = "welcome.cycle"
    case welcomeCycleTask = "welcome.cycle.task"
    case welcomeCycleGate = "welcome.cycle.gate"
    case welcomeCycleGrant = "welcome.cycle.grant"
    case welcomeCycleHandIn = "welcome.cycle.handIn"
    case welcomeCycleClose = "welcome.cycle.close"
    case welcomeNotYet = "welcome.notYet"
    case welcomeNotYetSessions = "welcome.notYet.sessions"
    case welcomeNotYetWorlds = "welcome.notYet.worlds"

    // Step 2: pair.
    case pairKeychain = "pair.keychain"
    case pairPairedWithOne = "pair.pairedWith.one"
    case pairPairedWithTwo = "pair.pairedWith.two"
    case pairPairedWithMany = "pair.pairedWith.many"
    case pairNoLongerPaired = "pair.noLongerPaired"

    // Step 3: how decisions work.
    case decisionsTitle = "decisions.title"
    case decisionsGrant = "decisions.grant"
    case decisionsAsk = "decisions.ask"
    /// Decisions are made in the app, behind Touch ID (CC-41): no console page opens for one.
    case decisionsConfirm = "decisions.confirm"
    case decisionsNever = "decisions.never"

    // Step 4: appearance.
    case appearanceTitle = "appearance.title"
    case appearanceLede = "appearance.lede"
    case appearanceSystem = "appearance.system"
    case appearanceSystemDetail = "appearance.system.detail"
    case appearanceLight = "appearance.light"
    case appearanceLightDetail = "appearance.light.detail"
    case appearanceDark = "appearance.dark"
    case appearanceDarkDetail = "appearance.dark.detail"
    case appearanceLater = "appearance.later"
    case appearanceWorld = "appearance.world"

    /// The cycle, a word to a line, in its order: Task, Gate, Grant, Hand-in and Close.
    public static let cycle: [OnboardingText] = [
        .welcomeCycleTask, .welcomeCycleGate, .welcomeCycleGrant, .welcomeCycleHandIn, .welcomeCycleClose,
    ]
    /// What this version does not do yet. Deciding from the Mac left the list once the app made
    /// its decisions itself (CC-41).
    public static let notYet: [OnboardingText] = [.welcomeNotYetSessions, .welcomeNotYetWorlds]
    /// How decisions work, in order.
    public static let decisions: [OnboardingText] = [.decisionsGrant, .decisionsAsk, .decisionsConfirm, .decisionsNever]

    /// An appearance's name, as the onboarding and CC's menu show it.
    public static func label(of appearance: Appearance) -> OnboardingText {
        switch appearance {
        case .system: .appearanceSystem
        case .light: .appearanceLight
        case .dark: .appearanceDark
        }
    }

    /// What an appearance does, under its name in the onboarding.
    public static func detail(of appearance: Appearance) -> OnboardingText {
        switch appearance {
        case .system: .appearanceSystemDetail
        case .light: .appearanceLightDetail
        case .dark: .appearanceDarkDetail
        }
    }
}

/// The onboarding's words, from its one strings file, Onboarding.strings: the model loads
/// it, and the views ask it for each word by key. Foundation reads the file on Linux too,
/// as a property list in the strings format.
///
/// A bundled app reads the copy make-app.sh puts in its Resources, and only that one. Run
/// from the repository, as `swift run`, the tests and RenderScreens run, the file comes
/// from this module's resources.
public struct OnboardingCopy: Equatable, Sendable {
    /// The file's name and extension, in this module's resources and in the app's.
    public static let resource = (name: "Onboarding", extension: "strings")

    /// Each word, by its key.
    public let words: [String: String]

    public init(words: [String: String]) {
        self.words = words
    }

    /// The words of a strings file.
    public init(contentsOf url: URL) throws {
        let data = try Data(contentsOf: url)
        guard let words = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String] else {
            throw CopyError(description: "\(url.lastPathComponent) holds something other than keys and words")
        }
        self.words = words
    }

    /// Why a strings file could not be read as the onboarding's copy.
    public struct CopyError: Error, CustomStringConvertible, Equatable {
        public let description: String
    }

    /// The file the app reads its copy from: the bundled app's own, in Contents/Resources,
    /// or, run from the repository, this module's.
    public static var file: URL? {
        if Bundle.main.bundleURL.pathExtension == "app" {
            return Bundle.main.url(forResource: resource.name, withExtension: resource.extension)
        }
        return Bundle.module.url(forResource: resource.name, withExtension: resource.extension)
    }

    /// The copy the app shows: the file's, read once. Where the file is missing or cannot be
    /// read, no words: each view then shows its key, and ``isComplete`` is false, which the
    /// app logs at launch.
    public static let shared: OnboardingCopy = {
        guard let file, let copy = try? OnboardingCopy(contentsOf: file) else { return OnboardingCopy(words: [:]) }
        return copy
    }()

    /// A word, by its key; the key itself where the file has no such word.
    public subscript(_ text: OnboardingText) -> String {
        words[text.rawValue] ?? text.rawValue
    }

    /// Where the person is: "Step 2 of 4".
    public func step(_ step: OnboardingStep) -> String {
        String(format: self[.footerStep], step.rawValue, OnboardingStep.allCases.count)
    }

    /// What the pair step says of this Mac's boards (CC-18): the board it is paired with,
    /// both for two, how many for more; or that it is no longer paired with any.
    public func line(_ line: OnboardingBoardsLine) -> String {
        switch line {
        case .noLongerPaired:
            return self[.pairNoLongerPaired]
        case .pairedWith(let boards):
            switch boards.count {
            case 0: return self[.pairNoLongerPaired]
            case 1: return String(format: self[.pairPairedWithOne], boards[0].description)
            case 2: return String(format: self[.pairPairedWithTwo], boards[0].description, boards[1].description)
            default: return String(format: self[.pairPairedWithMany], boards.count)
            }
        }
    }

    /// Whether the copy holds a word for every key the views ask for.
    public var isComplete: Bool {
        OnboardingText.allCases.allSatisfy { words[$0.rawValue] != nil }
    }

    /// The words no copy of CC's may hold, as whole words and in this case: the names of
    /// what this version does not do (an agent's tools connected, guarded or installed; a
    /// session to watch; a request to approve; a sign-in), and the product's full name,
    /// which the interface writes CC.
    public static let forbidden = ["Connected", "Guarded", "Installed", "Watch", "Approve", "Sign in", "CommitCycle"]

    /// Each word of ``forbidden`` the copy holds, with the key it is under, as whole words
    /// in any case: Approve is found in "Approve" and "approve", never in "approves".
    public var forbiddenWords: [(key: String, word: String)] {
        words.keys.sorted().flatMap { key in
            Self.forbidden.filter { Self.contains(words[key] ?? "", wholeWord: $0) }.map { (key: key, word: $0) }
        }
    }

    /// Whether `text` holds `word`, in any case, with no letter or digit right before or
    /// after it.
    static func contains(_ text: String, wholeWord word: String) -> Bool {
        var start = text.startIndex
        while let found = text.range(of: word, options: .caseInsensitive, range: start..<text.endIndex) {
            let before = found.lowerBound == text.startIndex ? nil : text[text.index(before: found.lowerBound)]
            let after = found.upperBound == text.endIndex ? nil : text[found.upperBound]
            if !(before?.isLetter ?? false) && !(before?.isNumber ?? false) && !(after?.isLetter ?? false) && !(after?.isNumber ?? false) {
                return true
            }
            start = text.index(after: found.lowerBound)
        }
        return false
    }
}
