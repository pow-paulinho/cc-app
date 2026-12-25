#if canImport(AppKit)
    import AppKit
    import QuartzCore
    import SwiftTerm
    import TermHarnessKit

    /// Watches the main thread and the display while the terminal draws.
    ///
    /// - Two run loop observers on the main run loop, in its common modes: one first of all
    ///   at after-waiting, when the thread wakes, and one last of all at before-waiting, after
    ///   Core Animation has committed and the thread is about to sleep. Between them is an
    ///   awake period. Every period in which SwiftTerm finished a frame is kept, with the
    ///   number of frames, for FrameStatistics.frameTimes.
    /// - A display link of its own on the view, asked for the display's maximum rate and never
    ///   paused, whose tick timestamps go to FrameStatistics.refreshes. At each tick it also
    ///   checks the window is frontmost.
    /// - TerminalView.onFramePresented, which SwiftTerm calls at the end of each Core Graphics
    ///   draw, to count frames.
    ///
    /// Everything here runs on the main thread; the frame counter alone is locked.
    @MainActor
    final class FrameMeter: NSObject {
        let frames = FrameCounter()
        private(set) var periods: [FrameStatistics.AwakePeriod] = []
        private(set) var tickTimestamps: [Double] = []
        /// targetTimestamp minus timestamp at each tick: the interval the system scheduled the
        /// link at, which main-thread delays do not change.
        private(set) var scheduledIntervals: [Double] = []
        private(set) var ticksNotFrontmost = 0
        /// When the main thread last woke, while it is awake; nil while it sleeps.
        private(set) var periodStart: Double?
        private var framesAtPeriodStart = 0
        private var observers: [CFRunLoopObserver] = []
        private var link: CADisplayLink?
        /// Periods and ticks are kept only while this is true.
        var recording = false
        var isFrontmost: () -> Bool = { true }

        /// Without `countRefreshes` there is no display link: attach needs the wakes only.
        func start(view: NSView, refreshRate: Int, countRefreshes: Bool = true) {
            let counter = frames
            TerminalView.onFramePresented = { counter.record() }
            let wake = CFRunLoopObserverCreateWithHandler(
                kCFAllocatorDefault, CFRunLoopActivity.afterWaiting.rawValue, true, CFIndex.min
            ) { [weak self] _, _ in
                // The observer is on the main run loop, so this is the main thread.
                MainActor.assumeIsolated { self?.awake() }
            }
            let sleep = CFRunLoopObserverCreateWithHandler(
                kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max
            ) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.asleep() }
            }
            for case let observer? in [wake, sleep] {
                CFRunLoopAddObserver(CFRunLoopGetMain(), observer, CFRunLoopMode.commonModes)
                observers.append(observer)
            }
            guard countRefreshes else { return }
            let link = view.displayLink(target: self, selector: #selector(tick(_:)))
            let rate = Float(max(refreshRate, 1))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func stop() {
            link?.invalidate()
            link = nil
            for observer in observers {
                CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, CFRunLoopMode.commonModes)
            }
            observers.removeAll()
            TerminalView.onFramePresented = nil
        }

        /// Drops what was kept, to start a measurement window.
        func reset() {
            periods.removeAll(keepingCapacity: true)
            tickTimestamps.removeAll(keepingCapacity: true)
            scheduledIntervals.removeAll(keepingCapacity: true)
            ticksNotFrontmost = 0
        }

        private func awake() {
            let time = now()
            periodStart = time
            framesAtPeriodStart = frames.value
        }

        private func asleep() {
            guard let start = periodStart else { return }
            let drawn = frames.value - framesAtPeriodStart
            if recording, drawn > 0 {
                periods.append(FrameStatistics.AwakePeriod(start: start, end: now(), frames: drawn))
            }
            // The next period starts at the next wake; until then the thread sleeps.
            periodStart = nil
            framesAtPeriodStart = frames.value
        }

        @objc func tick(_ link: CADisplayLink) {
            guard recording else { return }
            tickTimestamps.append(link.timestamp)
            scheduledIntervals.append(link.targetTimestamp - link.timestamp)
            if !isFrontmost() { ticksNotFrontmost += 1 }
        }
    }
#endif
