import Foundation

/// Turns what the Mac's frame meter saw into the two numbers of the first criterion: the p95
/// time spent per drawn frame, and the share of the display's refreshes that were missed.
/// The meter itself is AppKit and lives in the executable; the arithmetic is here, where
/// Linux tests it.
public enum FrameStatistics {
    /// The nearest-rank percentile: the smallest value with at least `percent` of the values
    /// at or below it. Nil for no values.
    public static func percentile(_ values: [Double], _ percent: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let rank = Int((percent / 100 * Double(sorted.count)).rounded(.up))
        return sorted[min(max(rank, 1), sorted.count) - 1]
    }

    /// One stretch of the main thread between waking and going back to sleep, from the run
    /// loop's after-waiting to its before-waiting, observed after Core Animation's commit, in
    /// which SwiftTerm drew `frames` frames. Times are monotonic seconds.
    public struct AwakePeriod: Sendable, Equatable, Codable {
        public var start: Double
        public var end: Double
        public var frames: Int

        public init(start: Double, end: Double, frames: Int) {
            self.start = start
            self.end = end
            self.frames = frames
        }
    }

    public struct FrameTimes: Sendable, Equatable, Codable {
        public var frames: Int
        public var p50Ms: Double
        public var p95Ms: Double
        public var p99Ms: Double
        public var maxMs: Double
    }

    /// The time spent per drawn frame. A frame's time is the whole awake period that drew it:
    /// the display link's tick, SwiftTerm's snapshot of the terminal, its Core Graphics draw,
    /// Core Animation's commit, and anything else the main thread did in that stretch. It is
    /// an upper bound on the frame's own cost. A period that drew several frames, because the
    /// thread never slept between them, gives each an equal share.
    ///
    /// Only periods that start at or after `from` and end at or before `to` count.
    public static func frameTimes(_ periods: [AwakePeriod], from: Double = -.infinity, to: Double = .infinity) -> FrameTimes? {
        var samples: [Double] = []
        for period in periods where period.frames > 0 && period.start >= from && period.end <= to {
            let share = max(0, period.end - period.start) / Double(period.frames) * 1000
            samples.append(contentsOf: repeatElement(share, count: period.frames))
        }
        guard !samples.isEmpty,
            let p50 = percentile(samples, 50), let p95 = percentile(samples, 95),
            let p99 = percentile(samples, 99), let maximum = samples.max()
        else { return nil }
        return FrameTimes(frames: samples.count, p50Ms: p50, p95Ms: p95, p99Ms: p99, maxMs: maximum)
    }

    public struct Refreshes: Sendable, Equatable, Codable {
        /// The display's refresh period the count is made at, from its maximum refresh rate.
        public var periodMs: Double
        public var refreshRateHz: Double
        /// Refreshes between the first and the last tick of the display link.
        public var refreshes: Int
        /// Refreshes the display link did not tick for: the main thread was busy across them.
        public var missed: Int
        public var ticks: Int
        /// The median interval between ticks: near the period when the display link ran at
        /// the display's rate. Low Power Mode or a display set below its maximum shows here.
        public var medianTickIntervalMs: Double

        public var missedRatio: Double { refreshes == 0 ? 0 : Double(missed) / Double(refreshes) }
    }

    /// Counts missed refreshes from the display link's ticks.
    ///
    /// The display link ticks on the main run loop once per refresh, with `timestamp` the
    /// time of the refresh it ticks for. When the main thread is busy across a refresh the
    /// link does not tick for it: the next tick's timestamp is two or more periods after the
    /// previous one. Each tick that lands `n` periods after the one before stands for `n - 1`
    /// missed refreshes. The share is missed over all refreshes from the first tick to the
    /// last; the replay runs the link unpaused for its whole length.
    public static func refreshes(timestamps: [Double], refreshRateHz: Double) -> Refreshes? {
        guard refreshRateHz > 0, timestamps.count >= 2 else { return nil }
        let period = 1 / refreshRateHz
        let ordered = timestamps.sorted()
        var missed = 0
        var intervals: [Double] = []
        for index in 1..<ordered.count {
            let gap = ordered[index] - ordered[index - 1]
            intervals.append(gap)
            let periods = Int((gap / period).rounded())
            if periods > 1 { missed += periods - 1 }
        }
        let refreshes = Int(((ordered[ordered.count - 1] - ordered[0]) / period).rounded())
        return Refreshes(
            periodMs: period * 1000,
            refreshRateHz: refreshRateHz,
            refreshes: refreshes,
            missed: missed,
            ticks: ordered.count,
            medianTickIntervalMs: (percentile(intervals, 50) ?? 0) * 1000
        )
    }
}
