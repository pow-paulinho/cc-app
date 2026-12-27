import Foundation
import SwiftTerm
import Testing

@testable import TermHarnessKit

@Suite struct ReplayTests {
    static func recording() throws -> ScriptRecording {
        try ScriptRecording(
            data: ScriptRecording.encode([
                (.start, 100.0, []),
                (.output, 100.5, Array("one\r\n".utf8)),
                (.input, 101.0, Array("typed".utf8)),
                (.output, 101.0, Array("two\r\n".utf8)),
                (.output, 160.0, Array("three\r\n".utf8)),
                (.output, 159.0, Array("four\r\n".utf8)),
                (.output, 159.5, []),
                (.end, 170.0, []),
            ]))
    }

    @Test func recordedSpeedKeepsGapsAndCutsLongOnes() throws {
        let steps = ReplaySchedule.steps(for: try Self.recording(), speed: .recorded, maxGap: 1.0)
        // Four output records with bytes; the empty one is skipped.
        #expect(steps.map(\.due) == [0, 0.5, 1.5, 1.5])
    }

    @Test func maxSpeedHasNoPauses() throws {
        let steps = ReplaySchedule.steps(for: try Self.recording(), speed: .max, maxGap: 1.0)
        #expect(steps.count == 4)
        #expect(steps.allSatisfy { $0.due == 0 })
    }

    @Test func inputIsNeverAStep() throws {
        let recording = try Self.recording()
        let steps = ReplaySchedule.steps(for: recording, speed: .max, maxGap: 1)
        let fed = steps.map { String(decoding: recording.data[$0.payload], as: UTF8.self) }.joined()
        #expect(fed == "one\r\ntwo\r\nthree\r\nfour\r\n")
        #expect(!fed.contains("typed"))
    }

    /// A clock that moves only when the feeder sleeps, so the test checks the schedule exactly.
    final class FakeClock: @unchecked Sendable {
        private let lock = NSLock()
        private var time = 1000.0
        private(set) var sleeps: [Double] = []
        func now() -> Double { lock.withLock { time } }
        func sleep(until deadline: Double) {
            lock.withLock {
                sleeps.append(deadline)
                if deadline > time { time = deadline }
            }
        }
    }

    final class Collected: @unchecked Sendable {
        let lock = NSLock()
        var bytes: [UInt8] = []
    }

    @Test func feederFeedsOnScheduleAndRepeats() throws {
        let recording = try Self.recording()
        let steps = ReplaySchedule.steps(for: recording, speed: .recorded, maxGap: 1.0)
        let clock = FakeClock()
        let collected = Collected()
        let feeder = ReplayFeeder(
            recording: recording, steps: steps,
            clock: { clock.now() }, sleepUntil: { clock.sleep(until: $0) },
            shouldRepeat: { passes in passes < 2 },
            sink: { data in collected.lock.withLock { collected.bytes += data } })
        feeder.run()
        let outcome = feeder.current
        #expect(outcome.passes == 2)
        #expect(outcome.recordsFed == 8)
        #expect(outcome.bytesFed == 2 * "one\r\ntwo\r\nthree\r\nfour\r\n".utf8.count)
        #expect(outcome.firstByte == 1000.0)
        // The second pass starts a quarter of a second after the first ends.
        #expect(clock.sleeps == [1000.0, 1000.5, 1001.5, 1001.5, 1001.75, 1002.25, 1003.25, 1003.25])
        #expect(outcome.lastByte == 1003.25)
        #expect(String(decoding: collected.bytes, as: UTF8.self) == String(repeating: "one\r\ntwo\r\nthree\r\nfour\r\n", count: 2))
        #expect(!outcome.cancelled)
    }

    final class FeederBox: @unchecked Sendable {
        var feeder: ReplayFeeder?
    }

    @Test func feederStopsWhenCancelled() throws {
        let recording = try Self.recording()
        let steps = ReplaySchedule.steps(for: recording, speed: .max, maxGap: 1.0)
        let box = FeederBox()
        let feeder = ReplayFeeder(
            recording: recording, steps: steps, clock: { 0 }, sleepUntil: { _ in },
            shouldRepeat: { _ in true },
            sink: { _ in box.feeder?.cancel() })
        box.feeder = feeder
        feeder.run()
        #expect(feeder.current.cancelled)
        #expect(feeder.current.recordsFed == 1)
        box.feeder = nil
    }

    final class ChecksBox: @unchecked Sendable {
        let checks: EngineChecks
        init(_ checks: EngineChecks) { self.checks = checks }
    }

    @Test func feederOnItsThreadIntoAHeadlessTerminal() async throws {
        let recording = try Self.recording()
        let steps = ReplaySchedule.steps(for: recording, speed: .max, maxGap: 1.0)
        let box = ChecksBox(EngineChecks(cols: 20, rows: 5))
        let feeder = ReplayFeeder(recording: recording, steps: steps, sink: { data in box.checks.feed([UInt8](data)) })
        feeder.start()
        var waited = 0
        while !feeder.isFinished, waited < 500 {
            try await Task.sleep(nanoseconds: 10_000_000)
            waited += 1
        }
        #expect(feeder.isFinished)
        let snapshot = box.checks.terminal.contentSnapshot(region: .all)
        let text = snapshot.rows.map(\.text).filter { !$0.isEmpty }
        #expect(text == ["one", "two", "three", "four"])
    }
}
