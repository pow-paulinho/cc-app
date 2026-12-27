import Foundation
import Testing

@testable import TermHarnessKit

@Suite struct FrameStatisticsTests {
    @Test func nearestRankPercentile() {
        let values = (1...100).map(Double.init)
        #expect(FrameStatistics.percentile(values, 95) == 95)
        #expect(FrameStatistics.percentile(values, 50) == 50)
        #expect(FrameStatistics.percentile(values, 100) == 100)
        #expect(FrameStatistics.percentile(values, 0) == 1)
        #expect(FrameStatistics.percentile([3, 1, 2], 50) == 2)
        #expect(FrameStatistics.percentile([], 95) == nil)
    }

    @Test func aPeriodThatDrewSeveralFramesSharesItsTime() throws {
        let periods = [
            FrameStatistics.AwakePeriod(start: 0.000, end: 0.004, frames: 1),
            FrameStatistics.AwakePeriod(start: 0.010, end: 0.022, frames: 2),
            FrameStatistics.AwakePeriod(start: 0.030, end: 0.031, frames: 0),
        ]
        let times = try #require(FrameStatistics.frameTimes(periods))
        #expect(times.frames == 3)
        #expect(abs(times.maxMs - 6) < 1e-9)
        #expect(abs(times.p50Ms - 6) < 1e-9)
    }

    @Test func onlyPeriodsInsideTheWindowCount() throws {
        let periods = [
            FrameStatistics.AwakePeriod(start: 0.0, end: 0.1, frames: 1),
            FrameStatistics.AwakePeriod(start: 1.0, end: 1.002, frames: 1),
            FrameStatistics.AwakePeriod(start: 2.9, end: 3.1, frames: 1),
        ]
        let times = try #require(FrameStatistics.frameTimes(periods, from: 0.5, to: 3.0))
        #expect(times.frames == 1)
        #expect(abs(times.p95Ms - 2) < 1e-9)
        #expect(FrameStatistics.frameTimes(periods, from: 5, to: 6) == nil)
    }

    @Test func p95OfAHundredFramesIsTheNinetyFifth() throws {
        let periods = (1...100).map { index in
            FrameStatistics.AwakePeriod(start: Double(index), end: Double(index) + Double(index) / 10_000, frames: 1)
        }
        let times = try #require(FrameStatistics.frameTimes(periods))
        #expect(abs(times.p95Ms - 9.5) < 1e-6)
        #expect(abs(times.p99Ms - 9.9) < 1e-6)
    }

    @Test func countsMissedRefreshesFromGaps() throws {
        let period = 1.0 / 120
        // Ten refreshes; the ticks for the third and the sixth and seventh never came.
        let ticks = [0, 1, 3, 4, 7, 8, 9, 10].map { Double($0) * period + 500 }
        let result = try #require(FrameStatistics.refreshes(timestamps: ticks, refreshRateHz: 120))
        #expect(result.refreshes == 10)
        #expect(result.missed == 3)
        #expect(result.ticks == 8)
        #expect(abs(result.missedRatio - 0.3) < 1e-9)
        #expect(abs(result.periodMs - 1000.0 / 120) < 1e-9)
    }

    @Test func toleratesJitterWithinAPeriod() throws {
        let period = 1.0 / 60
        let ticks = (0..<61).map { Double($0) * period + ($0 % 2 == 0 ? 0.0015 : -0.0015) }
        let result = try #require(FrameStatistics.refreshes(timestamps: ticks, refreshRateHz: 60))
        #expect(result.missed == 0)
        #expect(result.refreshes == 60)
        #expect(result.missedRatio == 0)
    }

    @Test func needsTwoTicksAndARate() {
        #expect(FrameStatistics.refreshes(timestamps: [1], refreshRateHz: 60) == nil)
        #expect(FrameStatistics.refreshes(timestamps: [1, 2], refreshRateHz: 0) == nil)
    }
}
