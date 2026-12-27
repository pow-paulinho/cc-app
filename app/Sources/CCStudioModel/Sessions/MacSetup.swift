import CCBoardView
// This Mac's sessions are CCSessions' data: the Studio's state holds them, and every target
// that links the Studio's model sees their types, a world's included (CC-57).
@_exported import CCSessions
import Foundation

// What the Studio knows of this Mac for its agent sessions (CC-57): the sessions the core
// reports, each board's checkout on this Mac as the person chose it, and where claude and
// cycle are. The app finds the programs in fixed install places and the person may choose
// others in an open panel; the core checks a checkout. Nothing here reads the disk or asks the
// core: CCPairing does, and hands the Studio what it found.
//
// CC-65: and where codex is, found and chosen the same way, which a session's start may run in
// claude's place.

/// The programs the sessions page names: Claude Code's `claude`, Codex's `codex` (CC-65), and
/// CC's `cycle`.
public enum MacProgram: String, Hashable, Sendable, CaseIterable {
    case claude
    case codex
    case cycle

    /// The name the program's file has: one chosen in its place must have it too, as the core
    /// runs only a claude named claude.
    public var fileName: String { rawValue }

    /// The usual install places, in the order the app looks in them: Claude Code's installer's,
    /// its older local install's, Homebrew's, the system's local one and bun's. These and the
    /// person's choice are all: the app runs no shell and reads no profile or PATH to find one.
    public static func usualPlaces(home: String) -> [String] {
        let home = home.count > 1 && home.hasSuffix("/") ? String(home.dropLast()) : home
        return ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.bun/bin"]
    }
}

/// Where a program is on this Mac.
public enum ProgramPlace: Equatable, Sendable {
    /// In the first of the usual install places that holds it, by its absolute path.
    case found(String)
    /// Chosen by the person in an open panel, by its absolute path.
    case chosen(String)
    /// In none of the usual install places, which are `searched`, and none chosen.
    case notFound(searched: [String])

    /// The program's absolute path, when the app has one.
    public var path: String? {
        switch self {
        case .found(let path), .chosen(let path): path
        case .notFound: nil
        }
    }
}

/// What the person chooses in an open panel on the sessions page: a board's checkout on this
/// Mac, or the claude, the codex (CC-65) or the cycle the app names.
public enum MacChoice: Hashable, Sendable {
    case checkout(BoardName)
    case program(MacProgram)
}

/// Why a file chosen as claude, codex or cycle is not taken. The app tells with a stat, and never runs it.
public enum ProgramFault: Equatable, Sendable {
    /// Nothing is there, or a link to nothing.
    case notThere
    /// A folder, or anything else but a file.
    case notAFile
    /// A file this Mac user cannot run.
    case notRunnable
    /// A file of another name than the program's.
    case otherName
}

/// Why a choice was not taken, which the sessions page says in words.
public enum ChoiceRefusal: Equatable, Sendable {
    /// The core's answer to `checkout.check`: refused, with its reason, or failed.
    case checkout(CheckoutCheck.Result)
    /// The file chosen at `path` is not the program.
    case program(MacProgram, path: String, ProgramFault)
    /// The folder at `path` could not be checked: the core did not answer, in words.
    case unchecked(path: String, trouble: String)
}

/// This Mac, as the sessions page shows it: each board's checkout as the core accepted it, where
/// claude, codex and cycle are, the choices the core is checking, and the last choice refused of each.
public struct MacSetup: Equatable, Sendable {
    /// Each board's checkout on this Mac: its top folder, as git names it.
    public var checkouts: [BoardName: String]
    /// Where claude, codex and cycle are; a program missing here has not been looked for yet.
    public var programs: [MacProgram: ProgramPlace]
    /// The choices whose folder the core is checking, each with the folder chosen.
    public var checking: [MacChoice: String]
    /// The last choice of each that was not taken; a choice taken since clears it.
    public var refusals: [MacChoice: ChoiceRefusal]

    public init(
        checkouts: [BoardName: String] = [:], programs: [MacProgram: ProgramPlace] = [:], checking: [MacChoice: String] = [:],
        refusals: [MacChoice: ChoiceRefusal] = [:]
    ) {
        self.checkouts = checkouts
        self.programs = programs
        self.checking = checking
        self.refusals = refusals
    }

    /// The claude the app names to the core, which it runs as `claude agents --json`: the one
    /// chosen, or the one found; nil when there is neither.
    public var claude: String? {
        programs[.claude]?.path
    }

    /// CC-65: the codex the app names to the core for a Codex session's start: the one chosen, or
    /// the one found; nil when there is neither.
    public var codex: String? {
        programs[.codex]?.path
    }
}

extension StudioState {
    /// This Mac's sessions, as the core reported them last. Nothing of them is written anywhere.
    public mutating func receiveSessions(_ view: SessionsView.Snapshot) {
        sessions = view
    }

    /// What the app knows of this Mac for its sessions, as CCPairing found it.
    public mutating func macChanged(_ mac: MacSetup) {
        self.mac = mac
    }

    /// The sessions on `board`, as the core bound them by their folder's `.zones/board.json`.
    public func sessions(on board: BoardName) -> [SessionsView.Session] {
        (sessions?.sessions.rows ?? []).filter { $0.board == board.description }
    }
}
