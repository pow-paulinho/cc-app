import Foundation

/// Every word of the onboarding, by its key in Onboarding.strings: the window's, its six
/// steps' and its footer's, and the item of CC's menu that opens it again. The views ask
/// ``OnboardingCopy`` for a word with one of these, and with
/// nothing else, so every key a view asks for is a case here, and a test holds the file to
/// exactly these keys. The rows the tools and the repositories host are the sessions page's,
/// in its words, as the pair step's view is the pairing view's (CC-68).
public enum OnboardingText: String, CaseIterable, Sendable {
    // The window, and CC's menu.
    case windowTitle = "window.title"
    case menuSetUp = "menu.setUp"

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

    // Step 2: pair.
    case pairKeychain = "pair.keychain"
    case pairPairedWithOne = "pair.pairedWith.one"
    case pairPairedWithTwo = "pair.pairedWith.two"
    case pairPairedWithMany = "pair.pairedWith.many"
    case pairNoLongerPaired = "pair.noLongerPaired"

    // Step 3: the tools (CC-68), claude, codex (CC-65) and cycle, each what it is for and what
    // cannot be done without it.
    case toolsTitle = "tools.title"
    case toolsLede = "tools.lede"
    case toolsClaude = "tools.claude"
    case toolsClaudeWithout = "tools.claude.without"
    // CC-65: codex, which starts a task's session in Codex.
    case toolsCodex = "tools.codex"
    case toolsCodexWithout = "tools.codex.without"
    case toolsCycle = "tools.cycle"
    case toolsCycleWithout = "tools.cycle.without"
    case toolsLater = "tools.later"

    // Step 4: the repositories (CC-68), each paired board's checkout on this Mac.
    case repositoriesTitle = "repositories.title"
    case repositoriesLede = "repositories.lede"
    case repositoriesNone = "repositories.none"
    case repositoriesLater = "repositories.later"

    // Step 5: how decisions work.
    case decisionsTitle = "decisions.title"
    case decisionsGrant = "decisions.grant"
    case decisionsAsk = "decisions.ask"
    /// Decisions are made in the app, behind Touch ID (CC-41): no console page opens for one.
    case decisionsConfirm = "decisions.confirm"
    case decisionsNever = "decisions.never"

    // Step 6: pick a world (CC-68), beside the appearance. The worlds are named as the Studio's
    // switcher names them, and the appearances as Settings' General tab does (CC-77).
    case worldTitle = "world.title"
    case worldLede = "world.lede"
    case worldChoices = "world.choices"
    case worldRooms = "world.rooms"
    case worldRoomsDetail = "world.rooms.detail"
    case worldOffice = "world.office"
    case worldOfficeDetail = "world.office.detail"
    case worldOrbit = "world.orbit"
    case worldOrbitDetail = "world.orbit.detail"
    case worldTerminal = "world.terminal"
    case worldTerminalDetail = "world.terminal.detail"
    case appearanceTitle = "appearance.title"
    case appearanceSystem = "appearance.system"
    case appearanceSystemDetail = "appearance.system.detail"
    case appearanceLight = "appearance.light"
    case appearanceLightDetail = "appearance.light.detail"
    case appearanceDark = "appearance.dark"
    case appearanceDarkDetail = "appearance.dark.detail"
    case worldLater = "world.later"

    /// The cycle, a word to a line, in its order: Task, Gate, Grant, Hand-in and Close.
    public static let cycle: [OnboardingText] = [
        .welcomeCycleTask, .welcomeCycleGate, .welcomeCycleGrant, .welcomeCycleHandIn, .welcomeCycleClose,
    ]
    /// How decisions work, in order.
    public static let decisions: [OnboardingText] = [.decisionsGrant, .decisionsAsk, .decisionsConfirm, .decisionsNever]

    /// What each program the tools show is for, then what cannot be done without it (CC-68). A
    /// program a later build adds to ``MacProgram`` shows as the sessions page shows it, until
    /// it has words here.
    public static let tools: [MacProgram: [OnboardingText]] = [
        .claude: [.toolsClaude, .toolsClaudeWithout],
        .codex: [.toolsCodex, .toolsCodexWithout],
        .cycle: [.toolsCycle, .toolsCycleWithout],
    ]

    /// A world's name, as the onboarding shows it: the switcher's (CC-50).
    public static func label(of world: World) -> OnboardingText {
        switch world {
        case .rooms: .worldRooms
        case .office: .worldOffice
        case .orbit: .worldOrbit
        case .terminal: .worldTerminal
        }
    }

    /// How a world shows the boards, under its name in the onboarding: what VoiceOver reads for
    /// it in the switcher, after its name.
    public static func detail(of world: World) -> OnboardingText {
        switch world {
        case .rooms: .worldRoomsDetail
        case .office: .worldOfficeDetail
        case .orbit: .worldOrbitDetail
        case .terminal: .worldTerminalDetail
        }
    }

    /// An appearance's name, as the onboarding and Settings' General tab show it (CC-77).
    public static func label(of appearance: Appearance) -> OnboardingText {
        switch appearance {
        case .system: .appearanceSystem
        case .light: .appearanceLight
        case .dark: .appearanceDark
        }
    }

    /// What an appearance does, under its name in the onboarding and in Settings' General tab.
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

    /// Where the person is: "Step 2 of 6".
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
