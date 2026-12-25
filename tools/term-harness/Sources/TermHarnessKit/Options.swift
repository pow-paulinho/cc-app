import Foundation

/// The harness's command line. Parsed here, where Linux tests it; the executable only acts.
public enum Command: Equatable, Sendable {
    case replay(ReplayOptions)
    case attach(AttachOptions)
    case inspect(recording: String)
    case engineChecks(out: String?)
    case help
}

public struct ReplayOptions: Equatable, Sendable {
    public var recording: String
    public var out: String
    public var speed: ReplaySpeed = .recorded
    /// The longest pause kept at recorded speed, in seconds.
    public var maxGap: Double = 1.0
    public var cols: Int?
    public var rows: Int?
    /// Lines the scrollback keeps. A run with --min-lines 100000 stops after the pass that
    /// reaches them, so a recording of fewer than 100,000 lines writes fewer than 200,000,
    /// and this keeps them all.
    public var scrollback: Int = 250_000
    public var renderer: ClaudeRenderer?
    /// Feed the recording again until the terminal holds this many lines.
    public var minLines: Int?

    public init(recording: String, out: String) {
        self.recording = recording
        self.out = out
    }
}

public struct AttachOptions: Equatable, Sendable {
    public var command: String
    public var arguments: [String]
    public var dumpScreen: String
    public var readyFile: String
    public var cols: Int = 120
    public var rows: Int = 40

    public init(command: String, arguments: [String], dumpScreen: String, readyFile: String) {
        self.command = command
        self.arguments = arguments
        self.dumpScreen = dumpScreen
        self.readyFile = readyFile
    }
}

public struct UsageError: Error, Equatable, CustomStringConvertible {
    public var description: String
    public init(_ description: String) { self.description = description }
}

public enum CommandLineParser {
    public static let usage = """
        usage:
          term-harness replay <recording> --out <results.json> [--speed recorded|max] [--max-gap <seconds>]
                       [--cols <n> --rows <n>] [--scrollback <lines>] [--renderer fullscreen|classic]
                       [--min-lines <n>]
          term-harness attach --command <program> [<argument>...] --dump-screen <path> --ready-file <path>
                       [--cols <n> --rows <n>]
          term-harness inspect <recording>
          term-harness engine-checks [--out <results.json>]

        replay and attach open a window and need macOS; inspect and engine-checks run anywhere.
        docs/proofs/terminal.md says what each measures and how to read the results.
        """

    /// The options of attach that end the command's own arguments.
    static let attachOptions: Set<String> = ["--dump-screen", "--ready-file", "--cols", "--rows"]

    public static func parse(_ arguments: [String]) throws(UsageError) -> Command {
        guard let subcommand = arguments.first else { throw UsageError("no subcommand") }
        let rest = Array(arguments.dropFirst())
        switch subcommand {
        case "replay": return .replay(try parseReplay(rest))
        case "attach": return .attach(try parseAttach(rest))
        case "inspect":
            guard rest.count == 1, !rest[0].hasPrefix("--") else { throw UsageError("inspect takes one recording") }
            return .inspect(recording: rest[0])
        case "engine-checks":
            if rest.isEmpty { return .engineChecks(out: nil) }
            guard rest.count == 2, rest[0] == "--out" else { throw UsageError("engine-checks takes only --out <path>") }
            return .engineChecks(out: rest[1])
        case "help", "--help", "-h": return .help
        default: throw UsageError("unknown subcommand \(subcommand)")
        }
    }

    static func parseReplay(_ arguments: [String]) throws(UsageError) -> ReplayOptions {
        var recording: String?
        var out: String?
        var options = ReplayOptions(recording: "", out: "")
        var index = 0
        func value(_ name: String) throws(UsageError) -> String {
            index += 1
            guard index < arguments.count else { throw UsageError("\(name) needs a value") }
            return arguments[index]
        }
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--out": out = try value(argument)
            case "--speed":
                let text = try value(argument)
                guard let speed = ReplaySpeed(rawValue: text) else { throw UsageError("--speed is recorded or max") }
                options.speed = speed
            case "--max-gap":
                let text = try value(argument)
                guard let seconds = Double(text), seconds >= 0, seconds.isFinite else {
                    throw UsageError("--max-gap takes a number of seconds")
                }
                options.maxGap = seconds
            case "--cols": options.cols = try positive(try value(argument), argument)
            case "--rows": options.rows = try positive(try value(argument), argument)
            case "--scrollback": options.scrollback = try positive(try value(argument), argument)
            case "--min-lines": options.minLines = try positive(try value(argument), argument)
            case "--renderer":
                let text = try value(argument)
                guard let renderer = ClaudeRenderer(rawValue: text) else {
                    throw UsageError("--renderer is fullscreen or classic")
                }
                options.renderer = renderer
            default:
                if argument.hasPrefix("--") { throw UsageError("unknown option \(argument)") }
                guard recording == nil else { throw UsageError("one recording at a time") }
                recording = argument
            }
            index += 1
        }
        guard let recording else { throw UsageError("replay needs a recording") }
        guard let out else { throw UsageError("replay needs --out <results.json>") }
        guard (options.cols == nil) == (options.rows == nil) else { throw UsageError("--cols and --rows go together") }
        options.recording = recording
        options.out = out
        return options
    }

    /// `--command` takes the program and every argument after it up to the next of attach's
    /// own options, which may come before or after it.
    static func parseAttach(_ arguments: [String]) throws(UsageError) -> AttachOptions {
        var command: [String]?
        var dump: String?
        var ready: String?
        var cols = 120
        var rows = 40
        var index = 0
        func value(_ name: String) throws(UsageError) -> String {
            index += 1
            guard index < arguments.count else { throw UsageError("\(name) needs a value") }
            return arguments[index]
        }
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--command":
                guard command == nil else { throw UsageError("one --command at a time") }
                var words: [String] = []
                while index + 1 < arguments.count, !attachOptions.contains(arguments[index + 1]) {
                    index += 1
                    words.append(arguments[index])
                }
                guard !words.isEmpty else { throw UsageError("--command needs a program") }
                command = words
            case "--dump-screen": dump = try value(argument)
            case "--ready-file": ready = try value(argument)
            case "--cols": cols = try positive(try value(argument), argument)
            case "--rows": rows = try positive(try value(argument), argument)
            default: throw UsageError("unknown argument \(argument)")
            }
            index += 1
        }
        guard let command, let program = command.first else { throw UsageError("attach needs --command <program>") }
        guard let dump else { throw UsageError("attach needs --dump-screen <path>") }
        guard let ready else { throw UsageError("attach needs --ready-file <path>") }
        var options = AttachOptions(command: program, arguments: Array(command.dropFirst()), dumpScreen: dump, readyFile: ready)
        options.cols = cols
        options.rows = rows
        return options
    }

    static func positive(_ text: String, _ name: String) throws(UsageError) -> Int {
        guard let number = Int(text), number > 0 else { throw UsageError("\(name) takes a positive whole number") }
        return number
    }
}
