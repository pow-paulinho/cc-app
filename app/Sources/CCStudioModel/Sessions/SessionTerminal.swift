import CCSessions
import Foundation

// A session's terminal in the app (CC-61): what the terminal view, CCTerminal, shows, decided
// here, where Linux tests it. The view runs only a launch this model checked, and passes on to
// it only what SwiftTerm hands it for the person: the model never types, and names no program
// of its own.

/// The attach the terminal view runs: the core's answer, checked. It is the app's herdr-core,
/// by an absolute path, attached to the terminal asked for, with the core's whole environment,
/// and nothing else: the view runs no shell and no other program.
public struct TerminalLaunch: Sendable, Equatable {
    /// The terminal, as the sessions view names it: `t7`.
    public let terminal: String
    /// The program, by its absolute path: the app's herdr-core.
    public let program: String
    /// argv[0], which is `program`.
    public let argv0: String
    /// The arguments after argv[0]: `attach`, `--` and the terminal.
    public let arguments: [String]
    /// The whole environment, as `NAME=value`. The view passes it as it is, and adds nothing.
    public let environment: [String]
    /// The folder it starts in.
    public let directory: String
    /// The terminal's size in cells, when herdr-core gives it: the view opens at it.
    public let size: TerminalCells?

    /// The program the core names for a session's terminal: herdr-core, and no other.
    public static let programName = "herdr-core"
    /// The most cells a side, as the core gives them.
    public static let cellsMax = 10_000

    /// The launch `result` names for `terminal`, when it is one the view may run: `ok`, for the
    /// terminal asked for, `herdr-core attach -- <terminal>` by an absolute path, from an absolute
    /// folder, with an environment of `NAME=value` entries, each name once. Any other is nil.
    public init?(_ result: TerminalAttach.Result, for terminal: String) {
        guard result.status == .ok, result.reason == nil, result.terminal == terminal, !terminal.isEmpty,
            let program = result.program, let argv = result.argv, let cwd = result.cwd, let env = result.env
        else { return nil }
        let clean = { (text: String) in !text.contains("\0") && !text.contains("\n") && !text.contains("\r") }
        guard program.hasPrefix("/"), clean(program), program.split(separator: "/").last.map(String.init) == Self.programName,
            argv == [program, "attach", "--", terminal], clean(terminal),
            cwd.hasPrefix("/"), clean(cwd)
        else { return nil }
        var names = Set<String>()
        for entry in env {
            guard let equals = entry.firstIndex(of: "="), !entry.contains("\0") else { return nil }
            let name = entry[..<equals]
            guard let first = name.first, first == "_" || first.isASCIILetter,
                name.allSatisfy({ $0 == "_" || $0.isASCIILetter || $0.isASCIIDigit }),
                names.insert(String(name)).inserted
            else { return nil }
        }
        switch (result.cols, result.rows) {
        case (nil, nil):
            size = nil
        case let (cols?, rows?) where (1...Self.cellsMax).contains(cols) && (1...Self.cellsMax).contains(rows):
            size = TerminalCells(cols: cols, rows: rows)
        default:
            return nil
        }
        self.terminal = terminal
        self.program = program
        self.argv0 = program
        self.arguments = Array(argv.dropFirst())
        self.environment = env
        self.directory = cwd
    }
}

/// A terminal's size in cells.
public struct TerminalCells: Sendable, Equatable {
    public let cols: Int
    public let rows: Int

    public init(cols: Int, rows: Int) {
        self.cols = cols
        self.rows = rows
    }
}

/// The words the place shows when no terminal runs in it: why, and, when the person can, the
/// button that opens it again.
public struct SessionTerminalNotice: Sendable, Equatable {
    public let title: String
    public let text: String?
    /// The button's words, when the person can open the terminal again.
    public let reopen: String?

    public init(title: String, text: String? = nil, reopen: String? = nil) {
        self.title = title
        self.text = text
        self.reopen = reopen
    }

    /// Asking the core for the attach.
    public static let opening = SessionTerminalNotice(title: "Opening the terminal…")
    /// The attach ended, and the core is asked why.
    public static let closing = SessionTerminalNotice(title: "The terminal is closed", text: "Asking herdr-core why…")
    /// The attach ended, and the session's terminal runs on: the person detached, or herdr-core let it go.
    public static let detached = SessionTerminalNotice(
        title: "The terminal is closed", text: "The session runs on in herdr-core.", reopen: "Open the terminal")
    /// No session of the sessions view runs in the terminal.
    public static let notListed = SessionTerminalNotice(
        title: "No session runs in this terminal", text: "The session has ended, or CC no longer lists it.", reopen: "Try again")
    /// The app's herdr-core is not running.
    public static let herdrNotRunning = SessionTerminalNotice(
        title: "herdr-core is not running", text: "The session's terminal is in herdr-core. It opens here once herdr-core runs again.",
        reopen: "Try again")
    /// herdr-core runs the terminal no more.
    public static let terminalEnded = SessionTerminalNotice(
        title: "The terminal has ended", text: "herdr-core no longer runs it, so there is nothing to show.")
    /// The core did not answer.
    public static let coreSilent = SessionTerminalNotice(
        title: "CC's core did not answer", text: "The terminal opens once the core answers.", reopen: "Try again")
    /// The core's answer is not an attach the view runs.
    public static let notRunnable = SessionTerminalNotice(
        title: "The terminal could not open", text: "The core named an attach that CC does not run.", reopen: "Try again")
    /// herdr-core's attach did not start.
    public static let failedToStart = SessionTerminalNotice(
        title: "The terminal could not open", text: "herdr-core did not start.", reopen: "Try again")

    /// The words for a refusal of the core's.
    public static func refused(_ reason: TerminalAttach.Refusal) -> SessionTerminalNotice {
        switch reason {
        case .notListed: .notListed
        case .herdrNotRunning: .herdrNotRunning
        case .terminalEnded: .terminalEnded
        }
    }

    /// What VoiceOver reads for the place: the title, and the text after it.
    public var voiceOver: String {
        [title, text].compactMap { $0 }.joined(separator: ". ")
    }
}

/// What the session's terminal place shows.
public enum SessionTerminalScreen: Sendable, Equatable {
    /// The core is asked: words, and no terminal.
    case asking(SessionTerminalNotice)
    /// The attach runs: the view shows the terminal, and the person's keys reach it.
    case attached(TerminalLaunch)
    /// No terminal runs: why, in words.
    case closed(SessionTerminalNotice)
}

/// Where the terminal sits in its place: at the session's own size, from the top left corner,
/// as long as it fits and the place keeps the size it opened at; once the place changes size,
/// or when the session's size does not fit, it fills the place, and the session follows it.
public struct TerminalFit: Sendable, Equatable {
    /// The size the place opened at, once it had one.
    public private(set) var opened: CGSize?
    /// Whether the terminal fills the place: from the first change of its size on.
    public private(set) var fills = false

    public init() {}

    /// The terminal's frame in a place of `bounds`, for a terminal whose session's size takes
    /// `session` (nil: no size to keep).
    public mutating func frame(in bounds: CGSize, session: CGSize?) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return CGRect(origin: .zero, size: bounds) }
        if let opened {
            if opened != bounds { fills = true }
        } else {
            opened = bounds
        }
        guard !fills, let session, session.width <= bounds.width, session.height <= bounds.height else {
            return CGRect(origin: .zero, size: bounds)
        }
        // AppKit's y runs up: the top left corner is at the place's height.
        return CGRect(x: 0, y: bounds.height - session.height, width: session.width, height: session.height)
    }
}

/// The session's terminal place (CC-61): it asks the core for the attach, and the view runs
/// the launch it checked. When the attach ends it asks the core again, and says why in words,
/// and the person can open it again. It never asks on its own after an attach ended: a session
/// whose attach keeps failing is not attached again and again.
@MainActor
public final class SessionTerminalModel {
    /// Asks the core for the attach of a terminal: CCCoreLink's `terminalAttach`.
    public typealias Attach = @Sendable (_ terminal: String) async throws -> TerminalAttach.Result

    public let terminal: String
    public private(set) var screen: SessionTerminalScreen = .asking(.opening) {
        didSet {
            guard screen != oldValue else { return }
            onChange?()
        }
    }
    /// Called after every change of the screen: the view's, to draw it again.
    public var onChange: (@MainActor () -> Void)?

    private let attach: Attach
    /// The latest question to the core, by number: an answer to any other is dropped.
    private var latest = 0
    /// Whether a question is under way.
    private var asking = false
    /// Whether the place is closed: it drops every answer, and takes no end of an attach.
    private var isClosed = false

    public init(terminal: String, attach: @escaping Attach) {
        self.terminal = terminal
        self.attach = attach
    }

    /// The place opened, or the person asked to open the terminal again: the core is asked for
    /// the attach. Nothing is asked while an attach runs or a question is under way.
    public func open() {
        isClosed = false
        guard !asking else { return }
        if case .attached = screen { return }
        screen = .asking(.opening)
        ask { result in
            if let launch = TerminalLaunch(result, for: self.terminal) { return .attached(launch) }
            if result.status == .refused, let reason = result.reason { return .closed(.refused(reason)) }
            return .closed(.notRunnable)
        }
    }

    /// The attach ended, with its exit status (nil: a signal ended it): the core is asked why,
    /// and the place says it. The terminal is not attached again until the person asks.
    public func ended(status: Int32?) {
        guard !isClosed, case .attached = screen else { return }
        screen = .asking(.closing)
        ask { result in
            if result.status == .refused, let reason = result.reason { return .closed(.refused(reason)) }
            return .closed(.detached)
        }
    }

    /// herdr-core's attach could not start.
    public func failedToStart() {
        guard !isClosed, case .attached = screen else { return }
        screen = .closed(.failedToStart)
    }

    /// The place closed: the attach ends, if it runs, and the session runs on in herdr-core.
    /// The answer still to come is dropped. Opened again, the place asks the core again.
    public func close() {
        isClosed = true
        latest += 1
        asking = false
        screen = .asking(.opening)
    }

    private func ask(_ screenFor: @escaping @MainActor (TerminalAttach.Result) -> SessionTerminalScreen) {
        latest += 1
        let number = latest
        let attach = self.attach
        let terminal = self.terminal
        asking = true
        Task { @MainActor [weak self] in
            let answer: Result<TerminalAttach.Result, any Error>
            do {
                answer = .success(try await attach(terminal))
            } catch {
                answer = .failure(error)
            }
            guard let self, number == self.latest else { return }
            self.asking = false
            switch answer {
            case .success(let result): self.screen = screenFor(result)
            case .failure: self.screen = .closed(.coreSilent)
            }
        }
    }
}

extension Character {
    fileprivate var isASCIILetter: Bool { isASCII && isLetter }
    fileprivate var isASCIIDigit: Bool { isASCII && isNumber }
}
