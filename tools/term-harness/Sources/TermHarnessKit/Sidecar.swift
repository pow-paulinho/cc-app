import Foundation

/// What record.sh writes next to a recording, `<recording>.json`: what the recording itself
/// cannot say. Nothing in it is the person's input.
public struct RecordingSidecar: Codable, Sendable, Equatable {
    public var renderer: ClaudeRenderer
    /// The terminal's size when recording began. script -r records no resize, and record.sh
    /// asks the person not to resize while it records.
    public var cols: Int
    public var rows: Int
    public var recordedAt: String?
    public var claudeCodeVersion: String?
    public var macOSVersion: String?
    public var term: String?
    public var termProgram: String?

    public static func path(for recording: String) -> String { recording + ".json" }

    /// The note next to `recording`, or nil when there is none. A note that does not parse
    /// is an error: a wrong size would replay the session at the wrong size.
    public static func load(for recording: String) throws -> RecordingSidecar? {
        let path = Self.path(for: recording)
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return try JSONDecoder().decode(RecordingSidecar.self, from: data)
    }
}

/// What the harness takes from the recording, the note and the options together, and the
/// notes it writes when they disagree.
public struct ReplayPlan: Sendable, Equatable {
    public var renderer: ClaudeRenderer
    public var rendererFromBytes: ClaudeRenderer
    public var cols: Int
    public var rows: Int
    public var notes: [String]

    public static func make(
        options: ReplayOptions, sidecar: RecordingSidecar?, summary: OutputScanner.Summary
    ) throws(UsageError) -> ReplayPlan {
        let fromBytes: ClaudeRenderer = summary.enteredAlternateScreen ? .fullscreen : .classic
        guard let renderer = options.renderer ?? sidecar?.renderer else {
            throw UsageError(
                "say which renderer made the recording with --renderer fullscreen|classic: there is no \(RecordingSidecar.path(for: options.recording)) from record.sh"
            )
        }
        guard let cols = options.cols ?? sidecar?.cols, let rows = options.rows ?? sidecar?.rows else {
            throw UsageError("say the size the session was recorded at with --cols and --rows: there is no note from record.sh")
        }
        var notes: [String] = []
        if renderer != fromBytes {
            notes.append(
                "the recording was declared \(renderer.rawValue), but its bytes show \(fromBytes.rawValue): "
                    + (fromBytes == .fullscreen ? "it entered the alternate screen" : "it never entered the alternate screen"))
        }
        if let sidecar, sidecar.cols != cols || sidecar.rows != rows {
            notes.append("replayed at \(cols)x\(rows), recorded at \(sidecar.cols)x\(sidecar.rows)")
        }
        return ReplayPlan(renderer: renderer, rendererFromBytes: fromBytes, cols: cols, rows: rows, notes: notes)
    }
}
