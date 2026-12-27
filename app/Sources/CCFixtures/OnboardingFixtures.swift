import CCStudioModel
import Foundation

/// This Mac in each state the onboarding's tools and repositories draw (CC-68), on the sessions
/// fixtures' Mac (CC-57): claude, codex (CC-65) and cycle found in the usual install places, in
/// none of them, chosen by the person, and a file chosen that is not the program; each paired
/// board's checkout not chosen yet, chosen, being checked, and refused. What the catalog draws,
/// and what the tests on Linux read.
public enum OnboardingFixtures {
    public static let ccApp = StudioFixtures.ccApp
    public static let commitcycle = StudioFixtures.commitcycle
    /// The person's home on the fixtures' Mac.
    public static let home = SessionsFixtures.home
    /// The boards this Mac is paired with, in the order they were paired.
    public static let boards = [ccApp, commitcycle]

    // MARK: - The tools

    /// claude in Claude Code's installer's place, and codex and cycle in Homebrew's.
    public static let toolsFound = MacSetup(programs: [
        .claude: .found("\(home)/.local/bin/claude"), .codex: .found("/opt/homebrew/bin/codex"), .cycle: .found("/opt/homebrew/bin/cycle"),
    ])

    /// None in any usual install place, and none chosen.
    public static let toolsNotFound = MacSetup(programs: [
        .claude: .notFound(searched: MacProgram.usualPlaces(home: home)),
        .codex: .notFound(searched: MacProgram.usualPlaces(home: home)),
        .cycle: .notFound(searched: MacProgram.usualPlaces(home: home)),
    ])

    /// Each chosen by the person in the open panel, from a folder the app does not look in.
    public static let toolsChosen = MacSetup(programs: [
        .claude: .chosen("\(home)/.npm-global/bin/claude"), .codex: .chosen("\(home)/.npm-global/bin/codex"),
        .cycle: .chosen("\(home)/tools/cycle"),
    ])

    /// claude and codex found, and cycle in no usual place, the file chosen for it refused as no cycle.
    public static let toolsRefused = MacSetup(
        programs: [
            .claude: .found("\(home)/.local/bin/claude"), .codex: .found("/opt/homebrew/bin/codex"),
            .cycle: .notFound(searched: MacProgram.usualPlaces(home: home)),
        ],
        refusals: [.program(.cycle): .program(.cycle, path: "\(home)/Downloads/cycle-0.1.26.tar.gz", .otherName)])

    // MARK: - The repositories

    /// No checkout chosen for either board.
    public static let repositoriesNotChosen = toolsFound

    /// Each board's checkout chosen, and taken by the core.
    public static let repositoriesChosen: MacSetup = {
        var setup = toolsFound
        setup.checkouts = [ccApp: "\(home)/code/cc-app", commitcycle: "\(home)/code/commitcycle"]
        return setup
    }()

    /// pow/cc-app's checkout taken, and the folder chosen for pow/commitcycle being checked.
    public static let repositoriesChecking: MacSetup = {
        var setup = toolsFound
        setup.checkouts = [ccApp: "\(home)/code/cc-app"]
        setup.checking[.checkout(commitcycle)] = "\(home)/code/commitcycle"
        return setup
    }()

    /// The core's refusal of a folder inside pow/commitcycle's checkout.
    public static let insideCheckout = CheckoutCheck.Result(
        board: commitcycle.description, path: "\(home)/code/commitcycle/apps", status: .refused, reason: .notTopLevel,
        top: "\(home)/code/commitcycle")

    /// pow/cc-app's checkout taken, and the folder chosen for pow/commitcycle refused.
    public static let repositoriesRefused: MacSetup = {
        var setup = toolsFound
        setup.checkouts = [ccApp: "\(home)/code/cc-app"]
        setup.refusals[.checkout(commitcycle)] = .checkout(insideCheckout)
        return setup
    }()
}
