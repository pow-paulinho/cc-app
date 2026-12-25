// term-harness: CC-4's measurement of SwiftTerm, and the `attach` interface CC-8 runs.
// docs/proofs/terminal.md says what it measures, how to run it and how to read what it
// writes. The parsing and the arithmetic are in TermHarnessKit; this file only dispatches.

import Foundation
import TermHarnessKit

func fail(_ message: String, status: Int32) -> Never {
    FileHandle.standardError.write(Data("term-harness: \(message)\n".utf8))
    exit(status)
}

let command: Command
do {
    command = try CommandLineParser.parse(Array(CommandLine.arguments.dropFirst()))
} catch {
    FileHandle.standardError.write(Data("term-harness: \(error)\n\n\(CommandLineParser.usage)\n".utf8))
    exit(64)
}

switch command {
case .help:
    print(CommandLineParser.usage)
    exit(0)

case .inspect(let recording):
    do {
        FileHandle.standardOutput.write(try RecordingReport(path: recording).harnessJSON())
        exit(0)
    } catch {
        fail("cannot read \(recording): \(error)", status: 66)
    }

case .engineChecks(let out):
    let report = EngineCheckReport()
    do {
        let data = try report.harnessJSON()
        if let out {
            try AttachOutput.writeAtomically(data, to: out)
        } else {
            FileHandle.standardOutput.write(data)
        }
    } catch {
        fail("cannot write the report: \(error)", status: 73)
    }
    exit(report.pass ? 0 : 1)

case .replay(let options):
    #if canImport(AppKit)
        MacHarness.replay(options)
    #else
        fail("replay opens a window and draws with AppKit, so it runs on macOS only", status: 69)
    #endif

case .attach(let options):
    #if canImport(AppKit)
        MacHarness.attach(options)
    #else
        fail("attach opens a window and draws with AppKit, so it runs on macOS only", status: 69)
    #endif
}
