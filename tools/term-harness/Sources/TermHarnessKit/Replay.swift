import Foundation

/// How fast the output of a recording is fed to the terminal.
public enum ReplaySpeed: String, Codable, Sendable, CaseIterable {
    /// Each output record at the moment it was recorded, relative to the first, with every
    /// pause longer than the maximum gap cut to that gap. The bursts, where Claude Code
    /// streams and redraws, keep their own pace, and the minutes a person spent reading or
    /// typing do not make the replay as long as the session was.
    case recorded
    /// Every record as soon as the previous one is parsed, as a flood through a PTY would.
    case max
}

/// One output record, and when it is due, in seconds from the start of its pass.
public struct ReplayStep: Sendable, Equatable {
    public var payload: Range<Int>
    public var due: Double
}

public enum ReplaySchedule {
    /// The steps of one pass over the recording's output records.
    public static func steps(for recording: ScriptRecording, speed: ReplaySpeed, maxGap: Double) -> [ReplayStep] {
        steps(for: recording.records, speed: speed, maxGap: maxGap)
    }

    public static func steps(for records: [ScriptRecording.Record], speed: ReplaySpeed, maxGap: Double) -> [ReplayStep] {
        var steps: [ReplayStep] = []
        var due = 0.0
        var previous: Double?
        for record in records where record.direction == .output && !record.payload.isEmpty {
            if speed == .recorded, let previous {
                // A clock set back while recording would give a negative gap.
                let gap = max(0, record.time - previous)
                due += min(gap, max(0, maxGap))
            }
            previous = record.time
            steps.append(ReplayStep(payload: record.payload, due: speed == .recorded ? due : 0))
        }
        return steps
    }
}

/// Feeds a recording's output to a sink on a thread of its own, on schedule, and says when
/// it fed the first and the last byte. The sink parses synchronously (SwiftTerm's
/// `TerminalView.feed(byteArray:)` from a background thread, or a headless Terminal under its
/// lock), so the main thread is left to draw, as with a real PTY.
///
/// A pass is one run over the steps. After each pass `shouldRepeat` is asked whether to feed
/// the recording again: the memory and find criteria are at 100,000 lines, and a session
/// shorter than that can be fed again until the terminal holds them. Every pass is recorded.
public final class ReplayFeeder: @unchecked Sendable {
    public struct Outcome: Sendable, Equatable {
        /// Monotonic seconds, from the feeder's clock.
        public var firstByte: Double?
        public var lastByte: Double?
        public var passes = 0
        public var bytesFed = 0
        public var recordsFed = 0
        public var cancelled = false
    }

    public typealias Clock = @Sendable () -> Double
    public typealias Sleeper = @Sendable (Double) -> Void

    private let data: Data
    private let steps: [ReplayStep]
    private let clock: Clock
    private let sleepUntil: Sleeper
    private let sink: @Sendable (Data) -> Void
    private let shouldRepeat: @Sendable (Int) -> Bool
    private let lock = NSLock()
    private var outcome = Outcome()
    private var cancelRequested = false
    private let done = DispatchSemaphore(value: 0)

    /// - Parameters:
    ///   - clock: monotonic seconds.
    ///   - sleepUntil: sleeps until the given time on `clock`.
    ///   - shouldRepeat: asked with the number of passes made so far.
    public init(
        recording: ScriptRecording,
        steps: [ReplayStep],
        clock: @escaping Clock = ReplayFeeder.monotonicSeconds,
        sleepUntil: @escaping Sleeper = ReplayFeeder.sleepUntil,
        shouldRepeat: @escaping @Sendable (Int) -> Bool = { _ in false },
        sink: @escaping @Sendable (Data) -> Void
    ) {
        self.data = recording.data
        self.steps = steps
        self.clock = clock
        self.sleepUntil = sleepUntil
        self.shouldRepeat = shouldRepeat
        self.sink = sink
    }

    public static let monotonicSeconds: Clock = {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }

    public static let sleepUntil: Sleeper = { deadline in
        let now = monotonicSeconds()
        if deadline > now {
            Thread.sleep(forTimeInterval: deadline - now)
        }
    }

    /// Starts the thread. Returns at once.
    public func start(qualityOfService: QualityOfService = .userInitiated) {
        let thread = Thread { [self] in
            self.run()
            self.done.signal()
        }
        thread.name = "term-harness-replay"
        thread.qualityOfService = qualityOfService
        thread.start()
    }

    /// Runs on the calling thread until every pass is fed. The tests call it directly.
    public func run() {
        var pass = 0
        // The pause between passes: a recording begins where a session begins.
        let passGap = 0.25
        var passStart = clock()
        repeat {
            for step in steps {
                if isCancelled { return finish(cancelled: true) }
                sleepUntil(passStart + step.due)
                let bytes = data[data.startIndex + step.payload.lowerBound..<data.startIndex + step.payload.upperBound]
                let now = clock()
                lock.withLock {
                    if outcome.firstByte == nil { outcome.firstByte = now }
                }
                sink(bytes)
                let after = clock()
                lock.withLock {
                    outcome.lastByte = after
                    outcome.bytesFed += bytes.count
                    outcome.recordsFed += 1
                }
            }
            pass += 1
            lock.withLock { outcome.passes = pass }
            passStart = clock() + passGap
        } while !isCancelled && shouldRepeat(pass)
        finish(cancelled: isCancelled)
    }

    private func finish(cancelled: Bool) {
        lock.withLock { outcome.cancelled = cancelled }
    }

    private var isCancelled: Bool { lock.withLock { cancelRequested } }

    public func cancel() { lock.withLock { cancelRequested = true } }

    public var current: Outcome { lock.withLock { outcome } }

    /// Whether the thread started by `start` has finished.
    public var isFinished: Bool {
        if done.wait(timeout: .now()) == .success {
            done.signal()
            return true
        }
        return false
    }
}
