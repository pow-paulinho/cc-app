#if canImport(AppKit)
    import AppKit
    import SwiftTerm
    import TermHarnessKit

    /// `term-harness replay`: replays a recording into SwiftTerm's AppKit view, frontmost,
    /// with App Nap off, and measures what CC-4's criteria ask of the recording's renderer.
    ///
    /// The order is the measurement's: the window comes forward; for the classic renderer the
    /// find literal is planted; the replay runs while the frame meter watches; the terminal
    /// settles; the recording is let go; memory is read before anything else allocates; then
    /// find, then the cell, DECRQM and mouse checks, which change the terminal. The results go
    /// to --out, and the exit status says the verdict.
    @MainActor
    final class ReplayRun: NSObject, TerminalViewDelegate {
        private let options: ReplayOptions
        private let replies = ReplyLog()
        private var results = HarnessResults()

        init(options: ReplayOptions) {
            self.options = options
        }

        func run() async -> Int32 {
            results.startedAt = Date().harnessTimestamp
            results.tool.build = Build.configuration
            if Build.configuration != "release" {
                results.notes.append("a debug build: build with -c release for numbers that stand")
            }

            // The recording, mapped, and what it says about itself.
            var recording: ScriptRecording?
            let plan: ReplayPlan
            do {
                log("reading \(options.recording)")
                let loaded = try ScriptRecording.load(contentsOf: URL(fileURLWithPath: options.recording))
                let summary = loaded.scanOutput()
                let sidecar = try RecordingSidecar.load(for: options.recording)
                plan = try ReplayPlan.make(options: options, sidecar: sidecar, summary: summary)
                results.recording.fileName = URL(fileURLWithPath: options.recording).lastPathComponent
                results.recording.bytes = loaded.data.count
                results.recording.sha256 = SHA256.hex(of: loaded.data)
                results.recording.records = loaded.records.count
                results.recording.inputRecords = loaded.inputRecordCount
                results.recording.durationSeconds = loaded.durationSeconds
                results.recording.renderer = plan.renderer
                results.recording.rendererFromBytes = plan.rendererFromBytes
                results.recording.recordedCols = sidecar?.cols
                results.recording.recordedRows = sidecar?.rows
                results.recording.claudeCodeVersion = sidecar?.claudeCodeVersion
                results.recording.output = summary
                results.notes.append(contentsOf: plan.notes)
                recording = loaded
            } catch {
                log("cannot replay \(options.recording): \(error)")
                return 66
            }
            let summary = results.recording.output

            // The view and its window.
            let font = harnessFont()
            let terminalOptions = TerminalOptions(cols: plan.cols, rows: plan.rows, scrollback: options.scrollback)
            let view = TerminalView(frame: .zero, font: font, options: terminalOptions)
            view.terminalDelegate = self
            let window = makeWindow(for: view, title: "term-harness replay: \(results.recording.fileName)")
            let frontmost = { NSApp.isActive && window.isKeyWindow && window.occlusionState.contains(.visible) }
            if !(await waitUntil(timeout: 10, frontmost)) {
                results.notes.append("the window was not frontmost before the replay began")
            }
            let dimensions = view.terminalDimensions
            results.terminal.cols = dimensions.cols
            results.terminal.rows = dimensions.rows
            results.terminal.scrollback = options.scrollback
            results.terminal.font = font.fontName
            results.terminal.fontSize = Double(font.pointSize)
            if dimensions.cols != plan.cols || dimensions.rows != plan.rows {
                results.notes.append(
                    "the view is \(dimensions.cols)x\(dimensions.rows), not the \(plan.cols)x\(plan.rows) asked for")
            }

            let screen = window.screen ?? NSScreen.main
            var display = HarnessResults.Display()
            display.name = screen?.localizedName ?? "unknown"
            display.maximumFramesPerSecond = screen?.maximumFramesPerSecond ?? 0
            display.backingScaleFactor = Double(screen?.backingScaleFactor ?? 0)
            results.display = display
            results.machine = MachineInfo.current()

            // App Nap off, and the display kept awake, for the whole run.
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .latencyCritical, .idleDisplaySleepDisabled],
                reason: "term-harness measures frame timing")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            var conditions = HarnessResults.Conditions()
            conditions.appNap =
                "off: a ProcessInfo activity (userInitiated, latencyCritical, idleDisplaySleepDisabled) held for the whole run"

            // The find literal, planted for the classic renderer.
            let findPlan = FindPlan.random()
            if plan.renderer == .classic {
                if recording!.outputContains(Array(findPlan.target.utf8)) || recording!.outputContains(Array(findPlan.anchor.utf8)) {
                    log("the recording already holds the random find literal; run again")
                    return 70
                }
                view.feed(byteArray: findPlan.preamble(rows: dimensions.rows)[...])
            }

            // The replay, watched.
            let meter = FrameMeter()
            meter.isFrontmost = frontmost
            meter.start(view: view, refreshRate: display.maximumFramesPerSecond)
            defer { meter.stop() }
            _ = await waitUntil(timeout: 2) { meter.frames.value > 0 }
            await pause(0.5)

            let steps = ReplaySchedule.steps(for: recording!, speed: options.speed, maxGap: options.maxGap)
            let minLines = options.minLines
            let growth = LineGrowth()
            // Optional, like the recording, so both can be let go before memory is read.
            var feeder: ReplayFeeder? = ReplayFeeder(
                recording: recording!,
                steps: steps,
                clock: { now() },
                sleepUntil: { deadline in
                    let current = now()
                    if deadline > current { Thread.sleep(forTimeInterval: deadline - current) }
                },
                shouldRepeat: { _ in
                    guard let minLines else { return false }
                    // A pass that added no line, because the recording erases what it wrote,
                    // would never reach the lines asked for: stop there.
                    let lines = Self.linesProduced(in: view)
                    return lines < minLines && growth.grew(to: lines)
                },
                sink: { data in view.feed(byteArray: [UInt8](data)[...]) })
            log("replaying \(steps.count) output records at \(options.speed.rawValue) speed")
            meter.reset()
            meter.recording = true
            feeder!.start(qualityOfService: .userInitiated)
            while !feeder!.isFinished {
                await pause(0.05)
            }
            let outcome = feeder!.current
            guard let firstByte = outcome.firstByte, let lastByte = outcome.lastByte else {
                log("the recording has no output to replay")
                return 66
            }
            // Settled: a frame finished after the last byte, and none for half a second since,
            // or five seconds passed.
            let settleDeadline = now() + 5
            while now() < settleDeadline {
                let last = meter.frames.lastFrame
                if last > lastByte, now() - last >= 0.5 { break }
                await pause(0.02)
            }
            meter.recording = false
            let windowEnd = max(meter.frames.lastFrame, lastByte)

            var replay = HarnessResults.Replay()
            replay.speed = options.speed
            replay.maxGapSeconds = options.maxGap
            replay.passes = outcome.passes
            replay.minimumLines = options.minLines
            replay.seconds = windowEnd - firstByte
            replay.bytesFed = outcome.bytesFed
            replay.framesDrawn = meter.periods.reduce(0) { $0 + $1.frames }
            replay.replyBytes = replies.totalBytes
            results.replay = replay
            conditions.ticksNotFrontmost = meter.ticksNotFrontmost
            conditions.frontmostThroughout = meter.ticksNotFrontmost == 0 && !meter.tickTimestamps.isEmpty
            results.conditions = conditions

            var measurements: [String: CriterionResult] = [:]
            let (frameTime, refreshes) = frameMeasurements(
                meter: meter, from: firstByte, to: windowEnd, refreshRate: display.maximumFramesPerSecond,
                frontmost: conditions.frontmostThroughout, ticksNotFrontmost: conditions.ticksNotFrontmost)
            measurements[frameTime.id] = frameTime
            measurements[refreshes.id] = refreshes

            // Let the recording go before memory is read: the file is mapped, and the
            // feeder and the recording hold the only references to it.
            feeder = nil
            recording = nil

            if plan.renderer == .classic {
                let kept = Self.oldestLine(in: view)
                let lines = Self.linesProduced(in: view)
                results.terminal.linesKept = kept == nil ? nil : lines
                results.terminal.oldestLineKept = kept.map(findPlan.isOldestLine) ?? false
                measurements["phys-footprint"] = memoryMeasurement(lines: lines, oldestKept: kept != nil, summary: summary)
                measurements["find-oldest-line"] = findMeasurement(view: view, plan: findPlan, oldest: kept, summary: summary)
                measurements["unicode-cells"] = cellMeasurement(view: view)
            } else {
                measurements["decrqm-2026"] = await synchronizedOutputMeasurement(view: view, summary: summary)
                measurements["mouse-reporting"] = await mouseMeasurement(view: view, window: window, summary: summary)
            }

            results.measurements = Criterion.ids(for: plan.renderer).compactMap { measurements[$0] }
            if TerminalProfiling.isRecording {
                results.notes.append(
                    "SWIFTTERM_PROFILE_STATS was on: SwiftTerm's own timing is in the frame times; run without it for the criteria")
                results.swiftTermIntervals = Dictionary(
                    TerminalProfiling.summaries().map { summary in
                        let key = summary.owner.map { "\(summary.event) (\($0))" } ?? summary.event
                        return (
                            key,
                            JSONValue.object([
                                "count": .integer(summary.count), "p50Ms": .number(summary.p50Ms),
                                "p99Ms": .number(summary.p99Ms), "maxMs": .number(summary.maxMs),
                                "totalMs": .number(summary.totalMs),
                            ])
                        )
                    }, uniquingKeysWith: { first, _ in first })
            }
            results.verdict = HarnessResults.verdict(of: results.measurements)

            do {
                try AttachOutput.writeAtomically(try results.harnessJSON(), to: options.out)
            } catch {
                log("cannot write \(options.out): \(error)")
                return 73
            }
            for measurement in results.measurements {
                let value = measurement.value.map { String(format: "%.3f", $0) + " " + (measurement.unit ?? "") } ?? "-"
                log("\(measurement.id): \(measurement.status.rawValue), \(value)\(measurement.reason.map { " (\($0))" } ?? "")")
            }
            log("verdict \(results.verdict.rawValue): \(options.out)")
            window.close()
            return HarnessResults.exitStatus(of: results.verdict)
        }

        // MARK: Measurements

        private func frameMeasurements(
            meter: FrameMeter, from: Double, to: Double, refreshRate: Int, frontmost: Bool, ticksNotFrontmost: Int
        ) -> (CriterionResult, CriterionResult) {
            let notFront: String?
            if meter.tickTimestamps.isEmpty {
                notFront = "the display link never ticked, so whether the window stayed frontmost is not known"
            } else if !frontmost {
                notFront = "the window was not frontmost, or its app not active, at \(ticksNotFrontmost) display ticks of the replay"
            } else {
                notFront = nil
            }
            let frameTime: CriterionResult
            if let notFront {
                frameTime = .notMeasured(id: "frame-time-p95", criterion: Criterion.frameTime, reason: notFront)
            } else if let times = FrameStatistics.frameTimes(meter.periods, from: from, to: to) {
                frameTime = .under(
                    id: "frame-time-p95", criterion: Criterion.frameTime, value: times.p95Ms, unit: "ms",
                    threshold: Thresholds.frameTimeP95Ms, detail: ["frameTimes": .encoding(times)])
            } else {
                frameTime = .notMeasured(
                    id: "frame-time-p95", criterion: Criterion.frameTime, reason: "SwiftTerm drew no frame during the replay")
            }

            let refreshes: CriterionResult
            let scheduled = (FrameStatistics.percentile(meter.scheduledIntervals, 50) ?? 0) * 1000
            let period = refreshRate > 0 ? 1000 / Double(refreshRate) : 0
            let timestamps = meter.tickTimestamps.filter { $0 >= from && $0 <= to }
            if let notFront {
                refreshes = .notMeasured(id: "missed-refreshes", criterion: Criterion.missedRefreshes, reason: notFront)
            } else if refreshRate <= 0 {
                refreshes = .notMeasured(
                    id: "missed-refreshes", criterion: Criterion.missedRefreshes,
                    reason: "the screen did not say its refresh rate")
            } else if scheduled > period * 1.5 {
                refreshes = .notMeasured(
                    id: "missed-refreshes", criterion: Criterion.missedRefreshes,
                    reason: String(
                        format: "the system ran the display link every %.2f ms, not at the display's %.2f ms: check Low Power Mode and the display's refresh rate setting",
                        scheduled, period))
            } else if let counted = FrameStatistics.refreshes(timestamps: timestamps, refreshRateHz: Double(refreshRate)) {
                var detail: [String: JSONValue] = ["refreshes": .encoding(counted)]
                detail["scheduledIntervalMs"] = .number(scheduled)
                refreshes = .under(
                    id: "missed-refreshes", criterion: Criterion.missedRefreshes, value: counted.missedRatio * 100,
                    unit: "%", threshold: Thresholds.missedRefreshRatio * 100, detail: detail)
            } else {
                refreshes = .notMeasured(
                    id: "missed-refreshes", criterion: Criterion.missedRefreshes,
                    reason: "the display link did not tick during the replay")
            }
            return (frameTime, refreshes)
        }

        private func memoryMeasurement(lines: Int, oldestKept: Bool, summary: OutputScanner.Summary) -> CriterionResult {
            guard let footprint = Memory.footprint() else {
                return .notMeasured(id: "phys-footprint", criterion: Criterion.memory, reason: "task_info refused TASK_VM_INFO")
            }
            let detail: [String: JSONValue] = [
                "physFootprintBytes": .integer(Int(footprint.current)),
                "physFootprintPeakBytes": .integer(Int(footprint.peak)),
                "physFootprintMiB": .number(Double(footprint.current) / 1_048_576),
                "linesKept": .integer(lines),
                "cols": .integer(results.terminal.cols),
                "scrollback": .integer(options.scrollback),
            ]
            if !oldestKept {
                return .notMeasured(
                    id: "phys-footprint", criterion: Criterion.memory,
                    reason: Self.lostLinesReason(summary: summary, scrollback: options.scrollback), detail: detail)
            }
            if lines < Thresholds.memoryLines {
                return .notMeasured(
                    id: "phys-footprint", criterion: Criterion.memory,
                    reason: "the terminal held \(lines) lines, fewer than \(Thresholds.memoryLines): replay with --min-lines \(Thresholds.memoryLines)",
                    detail: detail)
            }
            return .under(
                id: "phys-footprint", criterion: Criterion.memory, value: Double(footprint.current) / 1_000_000,
                unit: "MB", threshold: Double(Thresholds.physFootprintBytes) / 1_000_000, detail: detail)
        }

        private func findMeasurement(view: TerminalView, plan: FindPlan, oldest: String?, summary: OutputScanner.Summary)
            -> CriterionResult
        {
            guard let oldest, plan.isOldestLine(oldest) else {
                return .notMeasured(
                    id: "find-oldest-line", criterion: Criterion.find,
                    reason: Self.lostLinesReason(summary: summary, scrollback: options.scrollback))
            }
            // The anchor selects the second-oldest line, so findNext starts there.
            let options = SearchOptions()
            guard view.findNext(plan.anchor, options: options, scrollToResult: false) else {
                return .notMeasured(
                    id: "find-oldest-line", criterion: Criterion.find, reason: "the anchor on the second-oldest line was not found")
            }
            let start = now()
            let found = view.findNext(plan.target, options: options, scrollToResult: false)
            let milliseconds = (now() - start) * 1000
            let matches = view.searchMatchSummary(plan.target, options: options, limit: 10)
            let detail: [String: JSONValue] = [
                "found": .bool(found), "matches": .integer(matches.total),
                "linesSearched": .integer(Self.linesProduced(in: view)), "caseSensitive": .bool(false),
            ]
            guard found, matches.total == 1 else {
                return CriterionResult(
                    id: "find-oldest-line", criterion: Criterion.find, value: milliseconds, unit: "ms",
                    threshold: Thresholds.findMs, status: .fail,
                    reason: found ? "the literal matched \(matches.total) times, not once" : "findNext did not find the literal",
                    detail: detail)
            }
            return .under(
                id: "find-oldest-line", criterion: Criterion.find, value: milliseconds, unit: "ms",
                threshold: Thresholds.findMs, detail: detail)
        }

        private func cellMeasurement(view: TerminalView) -> CriterionResult {
            view.feed(byteArray: Array("\u{1B}c".utf8)[...])
            let results = CellCase.sample.map { cellCase -> CellResult in
                view.feed(byteArray: cellCase.probeBytes[...])
                let (row, column) = Self.cursorRow(in: view)
                return CellCheck.judge(cellCase, row: row, cursorColumn: column)
            }
            let failed = results.filter { !$0.pass }
            return CriterionResult(
                id: "unicode-cells", criterion: Criterion.cells,
                value: Double(results.count - failed.count), unit: "of \(results.count) cases",
                status: failed.isEmpty ? .pass : .fail,
                reason: failed.isEmpty ? nil : "wrong cells for: " + failed.map(\.name).joined(separator: ", "),
                detail: ["cases": .encoding(results)])
        }

        private func synchronizedOutputMeasurement(view: TerminalView, summary: OutputScanner.Summary) async
            -> CriterionResult
        {
            view.feed(byteArray: Array("\u{1B}c".utf8)[...])
            await pause(0.1)
            _ = replies.take()
            var states: [Int?] = []
            var collected: [UInt8] = []
            for prefix in ["", "\u{1B}[?2026h", "\u{1B}[?2026l"] {
                view.feed(byteArray: (Array(prefix.utf8) + ModeReport.query(privateMode: 2026))[...])
                var state: Int?
                _ = await waitUntil(timeout: 2) {
                    collected += self.replies.take()
                    state = ModeReport.state(forPrivateMode: 2026, in: collected)
                    return state != nil
                }
                collected.removeAll()
                states.append(state)
            }
            let pass = EngineChecks.judgeSynchronizedOutput(states)
            let names = states.map { $0.map(ModeReport.stateName) ?? "no answer" }
            return CriterionResult(
                id: "decrqm-2026", criterion: Criterion.decrqm, status: pass ? .pass : .fail,
                reason: pass ? nil : "answers were \(names.joined(separator: ", ")); expected reset, set, reset",
                detail: [
                    "answers": .array(names.map { .string($0) }),
                    "queriesInRecording": .integer(summary.synchronizedOutputQueries),
                    "synchronizedUpdatesInRecording": .integer(summary.synchronizedUpdateBegins),
                ])
        }

        /// A click at column 5, row 3 (one-based), through the view's own mouseDown and
        /// mouseUp, with the mouse modes the recording turned on.
        private func mouseMeasurement(view: TerminalView, window: NSWindow, summary: OutputScanner.Summary) async
            -> CriterionResult
        {
            let modes = MouseReport.modesToSet(recorded: summary.mouseModesSet)
            view.feed(byteArray: (Array("\u{1B}c".utf8) + MouseReport.setModes(modes))[...])
            await pause(0.1)
            _ = replies.take()
            let dimensions = view.terminalDimensions
            let cellWidth = view.bounds.width / CGFloat(max(dimensions.cols, 1))
            let cellHeight = view.bounds.height / CGFloat(max(dimensions.rows, 1))
            // The view is not flipped: rows count down from its top edge.
            let point = NSPoint(x: cellWidth * 4.5, y: view.bounds.height - cellHeight * 2.5)
            let location = view.convert(point, to: nil)
            func event(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(
                    with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
            guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else {
                return .notMeasured(id: "mouse-reporting", criterion: Criterion.mouse, reason: "AppKit made no mouse event")
            }
            view.mouseDown(with: down)
            view.mouseUp(with: up)
            var collected: [UInt8] = []
            _ = await waitUntil(timeout: 2) {
                collected += self.replies.take()
                return MouseReport.reports(in: collected).count >= 2
            }
            let reports = MouseReport.reports(in: collected)
            let expected = [
                MouseReport.Report(button: 0, column: 5, row: 3, press: true),
                MouseReport.Report(button: 0, column: 5, row: 3, press: false),
            ]
            let pass = Array(reports.prefix(2)) == expected
            return CriterionResult(
                id: "mouse-reporting", criterion: Criterion.mouse, status: pass ? .pass : .fail,
                reason: pass ? nil : "the view reported \(reports.count) SGR events, not a press and a release at column 5, row 3",
                detail: [
                    "modes": .array(modes.map { .integer($0) }),
                    "modesInRecording": .array(summary.mouseModesSet.map { .integer($0) }),
                    "reports": .encoding(reports),
                ])
        }

        // MARK: Reading the terminal

        /// Rows the normal buffer has produced, scrollback and screen, counting any it dropped.
        nonisolated static func linesProduced(in view: TerminalView) -> Int {
            view.terminalContentSnapshot(region: .history(maximumScrollbackRows: 0), buffer: .normal)?
                .capturedRange.upperBound ?? 0
        }

        /// The text of the normal buffer's first row, or nil when that row is gone: the
        /// scrollback dropped it or an erase removed it.
        static func oldestLine(in view: TerminalView) -> String? {
            guard let snapshot = view.terminalContentSnapshot(region: .rows(0..<1), buffer: .normal),
                let row = snapshot.rows.first, row.absoluteRow == 0
            else { return nil }
            return row.text
        }

        static func cursorRow(in view: TerminalView) -> ([TerminalCellSnapshot], Int) {
            guard let snapshot = view.terminalContentSnapshot(region: .history(maximumScrollbackRows: 0)) else {
                return ([], 0)
            }
            let index = snapshot.cursorRow - snapshot.capturedRange.lowerBound
            let row = snapshot.rows.indices.contains(index) ? snapshot.rows[index].cells : []
            return (row, snapshot.cursorColumn)
        }

        static func lostLinesReason(summary: OutputScanner.Summary, scrollback: Int) -> String {
            var causes: [String] = []
            if summary.scrollbackErases > 0 {
                causes.append("the recording erases the scrollback (CSI 3 J) \(summary.scrollbackErases) times")
            }
            if summary.fullResets > 0 { causes.append("the recording resets the terminal (RIS) \(summary.fullResets) times") }
            causes.append("or the scrollback of \(scrollback) lines dropped it: raise --scrollback")
            return "the line planted as the oldest is gone: " + causes.joined(separator: "; ")
        }

        // MARK: TerminalViewDelegate

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func send(source: TerminalView, data: ArraySlice<UInt8>) { replies.append(data) }
        func scrolled(source: TerminalView, position: Double) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
        // The recording's bell and clipboard requests do nothing during a replay.
        func bell(source: TerminalView) {}
        func bell(source: TerminalView, style: BellStyle) {}
        func clipboardCopy(source: TerminalView, content: Data) {}
    }

    /// Whether the terminal's line count grew since the last pass. Read on the feeder's thread.
    final class LineGrowth: @unchecked Sendable {
        private let lock = NSLock()
        private var last = -1

        func grew(to lines: Int) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            let grew = lines > last
            last = lines
            return grew
        }
    }
#endif
