import Foundation

/// The thresholds of CC-4, fixed before any measurement, in one place. docs/proofs/terminal.md
/// states the same numbers before any result; ThresholdTests keeps the two in step.
public enum Thresholds {
    /// Both renderers: the p95 time spent per drawn frame, in milliseconds, under this.
    public static let frameTimeP95Ms = 8.0
    /// Both renderers: missed refreshes at the display's refresh rate, as a share, under this.
    public static let missedRefreshRatio = 0.01
    /// Classic: phys_footprint after the replay, in bytes (decimal megabytes), under this...
    public static let physFootprintBytes = 300_000_000
    /// ... with at least this many lines kept in the terminal.
    public static let memoryLines = 100_000
    /// Classic: findNext for a literal whose only match is in the oldest line, in
    /// milliseconds, under this.
    public static let findMs = 200.0
}

/// A value in the results' `detail`, which holds what each measurement saw besides its number.
public enum JSONValue: Codable, Sendable, Equatable {
    case string(String)
    case number(Double)
    case integer(Int)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    /// Any Encodable value, as the results would write it.
    public static func encoding<T: Encodable>(_ value: T) -> JSONValue {
        guard let data = try? JSONEncoder().encode(value),
            let decoded = try? JSONDecoder().decode(JSONValue.self, from: data)
        else { return .null }
        return decoded
    }
}

/// Which of Claude Code's renderers made the recording.
public enum ClaudeRenderer: String, Codable, Sendable, CaseIterable {
    /// On the alternate screen.
    case fullscreen
    /// In the normal screen and its scrollback, with CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1.
    case classic
}

public struct CriterionResult: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable {
        case pass
        case fail
        /// The harness could not measure it on this run; `reason` says why. Not a pass.
        case notMeasured = "not measured"
    }

    /// A stable name: frame-time-p95, missed-refreshes, phys-footprint, find-oldest-line,
    /// unicode-cells, decrqm-2026, mouse-reporting.
    public var id: String
    /// The criterion, as docs/proofs/terminal.md words it.
    public var criterion: String
    public var value: Double?
    public var unit: String?
    /// The value must be under this.
    public var threshold: Double?
    public var status: Status
    public var reason: String?
    public var detail: [String: JSONValue]

    public init(
        id: String, criterion: String, value: Double? = nil, unit: String? = nil, threshold: Double? = nil,
        status: Status, reason: String? = nil, detail: [String: JSONValue] = [:]
    ) {
        self.id = id
        self.criterion = criterion
        self.value = value
        self.unit = unit
        self.threshold = threshold
        self.status = status
        self.reason = reason
        self.detail = detail
    }

    /// A measurement with a threshold: it passes when the value is under it.
    public static func under(
        id: String, criterion: String, value: Double, unit: String, threshold: Double,
        detail: [String: JSONValue] = [:]
    ) -> CriterionResult {
        CriterionResult(
            id: id, criterion: criterion, value: value, unit: unit, threshold: threshold,
            status: value < threshold ? .pass : .fail,
            reason: value < threshold ? nil : "\(value) \(unit) is not under \(threshold) \(unit)",
            detail: detail)
    }

    public static func notMeasured(id: String, criterion: String, reason: String, detail: [String: JSONValue] = [:])
        -> CriterionResult
    {
        CriterionResult(id: id, criterion: criterion, status: .notMeasured, reason: reason, detail: detail)
    }
}

/// The criteria's words, kept with their ids so the results and the document say the same.
public enum Criterion {
    public static let frameTime = "p95 time spent per drawn frame under 8 ms, window frontmost, App Nap off"
    public static let missedRefreshes = "missed refreshes under 1% at the display's refresh rate, window frontmost, App Nap off"
    public static let memory = "phys_footprint after the replay under 300 MB at 100,000 lines, scrollback set to keep them"
    public static let find = "findNext for a literal whose only match is in the oldest line under 200 ms"
    public static let cells = "a fixed sample of CJK, emoji with VS16, ZWJ sequences, flags and combining marks takes the expected cells"
    public static let decrqm = "the synchronized output query (DECRQM 2026) is answered"
    public static let mouse = "mouse reporting works"

    /// Which measurements the criteria ask of each renderer.
    public static func ids(for renderer: ClaudeRenderer) -> [String] {
        switch renderer {
        case .fullscreen:
            return ["frame-time-p95", "missed-refreshes", "decrqm-2026", "mouse-reporting"]
        case .classic:
            return ["frame-time-p95", "missed-refreshes", "phys-footprint", "find-oldest-line", "unicode-cells"]
        }
    }
}

public struct HarnessResults: Codable, Sendable {
    // Every part has a default and a public init, so the Mac half of the harness, in another
    // module, fills them in field by field.

    public struct Tool: Codable, Sendable {
        public var name = "term-harness"
        public var swiftTermVersion = SwiftTermPin.version
        public var swiftTermRevision = SwiftTermPin.revision
        /// release or debug: only a release build's numbers stand.
        public var build = "unknown"
        public var swiftTermRenderer = "Core Graphics"
        public init() {}
    }

    public struct Machine: Codable, Sendable {
        /// hw.model, such as Mac16,1.
        public var model = ""
        /// machdep.cpu.brand_string, such as Apple M4.
        public var chip = ""
        public var memoryBytes: UInt64 = 0
        public var macOSVersion = ""
        public var macOSBuild = ""
        public var lowPowerMode = false
        public init() {}
    }

    public struct Display: Codable, Sendable {
        public var name = ""
        /// NSScreen.maximumFramesPerSecond: the rate the refreshes are counted at.
        public var maximumFramesPerSecond = 0
        public var backingScaleFactor = 0.0
        public init() {}
    }

    public struct Conditions: Codable, Sendable {
        /// The window was key, its app active and the window visible at every display tick
        /// of the replay.
        public var frontmostThroughout = false
        public var ticksNotFrontmost = 0
        /// How App Nap was kept off.
        public var appNap = ""
        public init() {}
    }

    public struct Recording: Codable, Sendable {
        /// The file's name only: its folder can name the person.
        public var fileName = ""
        public var bytes = 0
        public var sha256 = ""
        public var records = 0
        public var inputRecords = 0
        public var durationSeconds = 0.0
        /// The renderer the recording was declared to use, by record.sh's note or --renderer.
        public var renderer = ClaudeRenderer.classic
        /// What the bytes show: the alternate screen means fullscreen.
        public var rendererFromBytes = ClaudeRenderer.classic
        /// The size record.sh noted, when it did.
        public var recordedCols: Int?
        public var recordedRows: Int?
        public var claudeCodeVersion: String?
        public var output = OutputScanner.Summary()
        public init() {}
    }

    public struct TerminalSetup: Codable, Sendable {
        public var cols = 0
        public var rows = 0
        public var scrollback = 0
        public var font = ""
        public var fontSize = 0.0
        /// Rows the normal buffer held after the replay, scrollback and screen.
        public var linesKept: Int?
        /// Whether the oldest line written was still the oldest line after the replay.
        public var oldestLineKept: Bool?
        public init() {}
    }

    public struct Replay: Codable, Sendable {
        public var speed = ReplaySpeed.recorded
        public var maxGapSeconds = 0.0
        public var passes = 0
        public var minimumLines: Int?
        public var seconds = 0.0
        public var bytesFed = 0
        public var framesDrawn = 0
        /// Bytes the terminal sent back during the replay (its answers to Claude Code's
        /// queries), which went nowhere.
        public var replyBytes = 0
        public init() {}
    }

    public enum Verdict: String, Codable, Sendable {
        case pass
        case fail
        /// Nothing failed, and something the criteria ask was not measured.
        case incomplete
    }

    public var schema = 1
    public var startedAt = ""
    public var tool = Tool()
    public var machine: Machine?
    public var display: Display?
    public var conditions: Conditions?
    public var recording = Recording()
    public var terminal = TerminalSetup()
    public var replay: Replay?
    public var measurements: [CriterionResult] = []
    /// SwiftTerm's own interval summaries (SWIFTTERM_PROFILE_STATS), for comparison only.
    public var swiftTermIntervals: [String: JSONValue]?
    public var notes: [String] = []
    public var verdict = Verdict.incomplete

    public init() {}

    public static func verdict(of measurements: [CriterionResult]) -> Verdict {
        if measurements.contains(where: { $0.status == .fail }) { return .fail }
        if measurements.isEmpty || measurements.contains(where: { $0.status == .notMeasured }) { return .incomplete }
        return .pass
    }

    /// The exit status that goes with a verdict: 0 only when everything passed, 1 when
    /// something failed, 2 when nothing failed and something was not measured.
    public static func exitStatus(of verdict: Verdict) -> Int32 {
        switch verdict {
        case .pass: return 0
        case .fail: return 1
        case .incomplete: return 2
        }
    }
}

/// The SwiftTerm this harness pins, as Package.swift and Package.resolved name it.
public enum SwiftTermPin {
    public static let version = "1.99.6"
    public static let revision = "2ac12e98beadedc67cd56e622285a38f369075b8"
}

extension Date {
    /// UTC, to the second, as the results write it.
    public var harnessTimestamp: String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: self)
    }
}
