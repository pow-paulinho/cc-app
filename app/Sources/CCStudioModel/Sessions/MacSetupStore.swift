import CCBoardView
import Foundation

/// The sessions page's choices (CC-57), kept in the app's defaults under three keys:
/// `checkouts`, each board's checkout on this Mac as the core accepted it, by `tenant/repo`; and
/// `claudePath` and `cyclePath`, the claude and the cycle a person chose in an open panel. Each
/// is written once a person chose it, and nothing else of this Mac is kept: the sessions are
/// held in memory only, and a program in a usual install place is looked for again at each
/// start. It holds choices and nothing else: CCPairing checks them before they are kept.
/// CC-65 adds a fourth, `codexPath`, the codex a person chose, kept the same way.
@MainActor
public final class MacSetupStore {
    private let defaults: UserDefaults?
    private var heldCheckouts: [BoardName: String]
    private var heldPrograms: [MacProgram: String]

    /// A store in `defaults`: the app's, `.standard`. A value that is not an absolute path, or
    /// a checkout's board that is not `tenant/repo`, reads as none.
    public init(defaults: UserDefaults) {
        self.defaults = defaults
        var checkouts: [BoardName: String] = [:]
        for (board, path) in defaults.dictionary(forKey: AppDefaults.checkouts) ?? [:] {
            guard let board = BoardName(board), let path = path as? String, Self.isAbsolute(path) else { continue }
            checkouts[board] = path
        }
        heldCheckouts = checkouts
        var programs: [MacProgram: String] = [:]
        for program in MacProgram.allCases {
            if let path = defaults.string(forKey: Self.key(for: program)), Self.isAbsolute(path) { programs[program] = path }
        }
        heldPrograms = programs
    }

    /// A store that keeps its choices in memory only: tests' and the catalog's, which write nothing.
    public init(holding checkouts: [BoardName: String] = [:], programs: [MacProgram: String] = [:]) {
        defaults = nil
        heldCheckouts = checkouts
        heldPrograms = programs
    }

    /// The defaults key of a program's choice: `claudePath`, `codexPath` or `cyclePath`.
    public static func key(for program: MacProgram) -> String {
        switch program {
        case .claude: AppDefaults.claudePath
        case .codex: AppDefaults.codexPath
        case .cycle: AppDefaults.cyclePath
        }
    }

    /// Each board's checkout on this Mac, as the core accepted it.
    public var checkouts: [BoardName: String] { heldCheckouts }

    /// Keeps `path` as the board's checkout on this Mac, or forgets it with nil.
    public func setCheckout(_ path: String?, for board: BoardName) {
        heldCheckouts[board] = path
        if heldCheckouts.isEmpty {
            defaults?.removeObject(forKey: AppDefaults.checkouts)
        } else {
            defaults?.set(Dictionary(uniqueKeysWithValues: heldCheckouts.map { ($0.key.description, $0.value) }), forKey: AppDefaults.checkouts)
        }
    }

    /// The program a person chose, by its absolute path: nil until they chose one.
    public func chosen(_ program: MacProgram) -> String? {
        heldPrograms[program]
    }

    /// Keeps `path` as the program a person chose, or forgets the choice with nil.
    public func setChosen(_ path: String?, for program: MacProgram) {
        heldPrograms[program] = path
        if let path {
            defaults?.set(path, forKey: Self.key(for: program))
        } else {
            defaults?.removeObject(forKey: Self.key(for: program))
        }
    }

    /// A path from the root, on one line: what the open panel gives, and nothing else is kept.
    nonisolated static func isAbsolute(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\0" })
    }
}
