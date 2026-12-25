import Foundation

/// What `inspect` prints: a recording described without replaying it, so the owner can check
/// a recording is the one meant before a long replay. It prints counts and digests only,
/// never a byte of the input records.
public struct RecordingReport: Codable, Sendable {
    public var fileName: String
    public var bytes: Int
    public var sha256: String
    public var records: Int
    public var outputRecords: Int
    public var inputRecords: Int
    public var durationSeconds: Double
    public var rendererFromBytes: ClaudeRenderer
    public var output: OutputScanner.Summary
    public var sidecar: RecordingSidecar?

    public init(path: String) throws {
        let recording = try ScriptRecording.load(contentsOf: URL(fileURLWithPath: path))
        let summary = recording.scanOutput()
        fileName = URL(fileURLWithPath: path).lastPathComponent
        bytes = recording.data.count
        sha256 = SHA256.hex(of: recording.data)
        records = recording.records.count
        outputRecords = recording.records.lazy.filter { $0.direction == .output }.count
        inputRecords = recording.inputRecordCount
        durationSeconds = recording.durationSeconds
        rendererFromBytes = summary.enteredAlternateScreen ? .fullscreen : .classic
        output = summary
        sidecar = try RecordingSidecar.load(for: path)
    }
}

/// What `engine-checks` prints: the cell, DECRQM and mouse checks against the headless
/// engine. These are SwiftTerm's own answers with nothing drawn; the replay's results run the
/// same checks through the AppKit view and are the ones the criteria are judged on.
public struct EngineCheckReport: Codable, Sendable {
    public var swiftTermVersion = SwiftTermPin.version
    public var cells: [CellResult]
    public var synchronizedOutput: EngineChecks.ModeQuery
    public var mouse: EngineChecks.MouseResult
    public var pass: Bool

    public init() {
        let checks = EngineChecks()
        cells = checks.cells()
        synchronizedOutput = checks.synchronizedOutputQuery()
        mouse = checks.mouse(recordedModes: [])
        pass = cells.allSatisfy(\.pass) && synchronizedOutput.pass && mouse.pass
    }
}

extension Encodable {
    /// Pretty, with sorted keys, ending in a line feed: how every file the harness writes looks.
    public func harnessJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(self)
        data.append(0x0A)
        return data
    }
}
