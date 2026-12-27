import CCBoardView
import CCCoreLink
import CCStudioModel
import Foundation

// This Mac's agent sessions in the Studio (CC-57), as the app makes them and the tests make
// them too: the sessions the core reports while the window is open, and since CC-67 while it is
// closed and the app wants them, for the questions of the sessions the person started; and the
// sessions page's choices, each board's checkout on this Mac, which the core checks, and the
// claude, the codex (CC-65) and the cycle the app names, which a stat checks. What is taken is
// kept in the app's defaults (``MacSetupStore``), and nothing else of this Mac is: nothing is
// written to Claude Code's settings or Codex's, and nothing here starts, stops or types into a
// session.

/// How the app tells a file is claude, codex or cycle, with a stat and nothing more: it never runs one
/// to find out. It finds them only in the usual install places (``MacProgram/usualPlaces(home:)``),
/// never through a shell, a profile or PATH; a person may choose another in an open panel.
public struct ProgramFiles: Sendable {
    /// What is wrong with the file at a path as a program: nil when it is one this Mac user can run.
    let fault: @Sendable (String) -> ProgramFault?

    public init(fault: @escaping @Sendable (String) -> ProgramFault?) {
        self.fault = fault
    }

    /// The Mac's own files: what a link leads to counts, and it must be a file this Mac user can run.
    public static let system = ProgramFiles { path in
        let files = FileManager.default
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: path, isDirectory: &isFolder) else { return .notThere }
        if isFolder.boolValue { return .notAFile }
        let target = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard (try? files.attributesOfItem(atPath: target))?[.type] as? FileAttributeType == .typeRegular else { return .notAFile }
        return files.isExecutableFile(atPath: path) ? nil : .notRunnable
    }

    /// Whether the file chosen at `path` can be `program`: an absolute path to a file of its name
    /// that this Mac user can run.
    public func check(_ program: MacProgram, path: String) -> ProgramFault? {
        guard path.hasPrefix("/"), !path.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\0" }) else { return .notThere }
        guard URL(fileURLWithPath: path).lastPathComponent == program.fileName else { return .otherName }
        return fault(path)
    }

    /// Where `program` is: in the first usual install place that holds it as a program, or in none.
    public func find(_ program: MacProgram, home: String) -> ProgramPlace {
        let places = MacProgram.usualPlaces(home: home)
        for folder in places where fault("\(folder)/\(program.fileName)") == nil {
            return .found("\(folder)/\(program.fileName)")
        }
        return .notFound(searched: places)
    }
}

/// The Studio's link to this Mac's sessions: the window's events start and stop the core's
/// sessions poll, its views go to the model, and the sessions page's Choose… opens an open panel
/// whose choice is checked, kept and shown.
@MainActor
public final class SessionsLink {
    /// The sessions' poll, while the build has a core.
    public let poller: SessionsPoller?
    private let core: (any CoreCalling)?
    private let store: MacSetupStore
    private let files: ProgramFiles
    private let home: String
    private weak var model: StudioModel?
    private var mac: MacSetup
    /// Each check of a checkout under way, by its board.
    private var checks: [BoardName: Task<Void, Never>] = [:]
    /// The claude last named to the poll, which hears of a change only.
    private var named: String??
    /// Whether the poll asks while the window is closed, as the app last said (CC-67).
    private var whileClosed = false

    /// Opens the open panel for a choice, over the Studio, and answers the absolute path chosen,
    /// or nil when the person canceled: the app's, set once the window exists.
    public var panel: (@MainActor (MacChoice) async -> String?)?

    /// A link asking `core`, the supervisor, or nothing when the build has none; keeping its
    /// choices in `store`; telling programs with `files`, in the usual places under `home`. The
    /// poll asks every `interval` while the window is open, and every `closedInterval` while it
    /// is closed and the app wants it to (CC-67).
    public init(
        core: (any CoreCalling)?, store: MacSetupStore, files: ProgramFiles = .system, home: String,
        interval: Duration = SessionsPoller.openInterval, closedInterval: Duration = SessionsPoller.closedInterval
    ) {
        self.core = core
        self.poller = core.map { SessionsPoller(core: $0, interval: interval, closedInterval: closedInterval) }
        self.store = store
        self.files = files
        self.home = home
        mac = MacSetup(checkouts: store.checkouts)
        lookForPrograms()
    }

    /// The window's events, each to the poll, in the order they came. As the window opens and
    /// comes forward, the programs are looked for again: one installed since is found. The close
    /// ends once the round under way is over, and the core gets nothing more of the window's poll
    /// until the window opens again (CC-64): only the closed window's, naming no claude, while
    /// the app wants it (CC-67).
    public var events: StudioWindowEvents {
        StudioWindowEvents(
            opened: { [weak self] in
                await self?.programsMayHaveChanged()
                await self?.nameClaude()
                await self?.poller?.windowOpened()
            },
            cameForward: { [weak self] in
                await self?.programsMayHaveChanged()
                await self?.poller?.windowCameForward()
            },
            closed: { [weak self] in
                guard let poller = self?.poller else { return }
                await poller.windowClosed()
                await poller.roundsDone()
            })
    }

    /// Hands the model this Mac as the link knows it, and every view of the sessions the poll
    /// publishes, from now on.
    public func feed(_ model: StudioModel) {
        self.model = model
        model.macChanged(mac)
        guard let poller else { return }
        let views = poller.views
        Task { [weak model] in
            for await view in views {
                model?.receivedSessions(view)
            }
        }
    }

    /// What this Mac is, as the sessions page shows it.
    public var setup: MacSetup { mac }

    /// Whether the poll asks while the window is closed (CC-67): every 5 seconds, naming no claude.
    /// The app wants it while the Island shows or a paired board's Questions notifications are on
    /// (``QuestionsPoll``), and says so at each change of either and of the boards paired; the
    /// poll hears of a change only.
    public func pollWhileClosed(_ wanted: Bool) async {
        guard wanted != whileClosed else { return }
        whileClosed = wanted
        await poller?.pollWhileClosed(wanted)
    }

    // MARK: - Choices

    /// Choose…: the open panel, then the choice it gave is checked, and kept once it passes. A
    /// press while the core checks the board's last choice opens nothing.
    public func choose(_ choice: MacChoice) {
        guard let panel else { return }
        choose(choice, panel: panel)
    }

    /// Choose… with an open panel of the caller's: the onboarding's, over its own window (CC-68).
    /// The choice is checked and kept as the sessions page's is.
    public func choose(_ choice: MacChoice, panel: @escaping @MainActor (MacChoice) async -> String?) {
        guard mac.checking[choice] == nil else { return }
        Task { [weak self] in
            guard let path = await panel(choice) else { return }
            await self?.choose(choice, path: path)
        }
    }

    /// Checks `path` for the choice, and keeps it once it passes: a program with a stat, a
    /// checkout through the core. One refused is said, and what was kept before stays.
    public func choose(_ choice: MacChoice, path: String) async {
        switch choice {
        case .program(let program):
            if let fault = files.check(program, path: path) {
                mac.refusals[choice] = .program(program, path: path, fault)
            } else {
                store.setChosen(path, for: program)
                mac.programs[program] = .chosen(path)
                mac.refusals[choice] = nil
            }
            changed()
            if program == .claude { await nameClaude() }
        case .checkout(let board):
            guard mac.checking[choice] == nil else { return }
            mac.checking[choice] = path
            changed()
            let task = Task { [weak self] in
                await self?.check(board, path: path)
                return
            }
            checks[board] = task
            await task.value
        }
    }

    /// Waits until every check of a checkout under way is over.
    public func checksDone() async {
        while let task = checks.values.first {
            await task.value
        }
    }

    private func check(_ board: BoardName, path: String) async {
        let choice = MacChoice.checkout(board)
        defer {
            mac.checking[choice] = nil
            checks[board] = nil
            changed()
        }
        guard let core else {
            mac.refusals[choice] = .unchecked(path: path, trouble: "CC's core has not started.")
            return
        }
        do {
            let answer = try await core.checkoutCheck(board.description, path: path)
            if answer.status == .ok, let checkout = answer.checkout {
                store.setCheckout(checkout, for: board)
                mac.checkouts[board] = checkout
                mac.refusals[choice] = nil
            } else {
                mac.refusals[choice] = .checkout(answer)
            }
        } catch {
            mac.refusals[choice] = .unchecked(path: path, trouble: CoreTrouble.describe(error))
        }
    }

    // MARK: - The programs

    /// claude, codex and cycle: the one chosen while it still is a program, else the one in the first
    /// usual place that holds it.
    private func lookForPrograms() {
        for program in MacProgram.allCases {
            if let chosen = store.chosen(program), files.check(program, path: chosen) == nil {
                mac.programs[program] = .chosen(chosen)
            } else {
                mac.programs[program] = files.find(program, home: home)
            }
        }
    }

    /// Looks for claude, codex and cycle again, as the window's events do as it opens and comes
    /// forward: the onboarding's, as its tools show (CC-68).
    public func lookForProgramsAgain() async {
        await programsMayHaveChanged()
    }

    private func programsMayHaveChanged() async {
        let before = mac.programs
        lookForPrograms()
        guard mac.programs != before else { return }
        changed()
        await nameClaude()
    }

    /// Names claude to the poll, when it changed.
    private func nameClaude() async {
        let claude = mac.claude
        guard named != .some(claude) else { return }
        named = .some(claude)
        await poller?.name(claude: claude)
    }

    private func changed() {
        model?.macChanged(mac)
    }
}

extension StudioWindowEvents {
    /// These events, then `other`'s, each once the one before it has finished.
    public func followed(by other: StudioWindowEvents) -> StudioWindowEvents {
        StudioWindowEvents(
            opened: {
                await opened()
                await other.opened()
            },
            cameForward: {
                await cameForward()
                await other.cameForward()
            },
            closed: {
                await closed()
                await other.closed()
            })
    }
}
