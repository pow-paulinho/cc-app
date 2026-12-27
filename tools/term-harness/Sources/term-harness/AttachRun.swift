#if canImport(AppKit)
    import AppKit
    import SwiftTerm
    import TermHarnessKit

    /// `term-harness attach`: runs a program in the harness's terminal view and says when the
    /// view first showed its output, for CC-8.
    ///
    /// The program runs in SwiftTerm's LocalProcessTerminalView, in a pseudo-terminal of the
    /// asked size. The harness writes nothing to it: what reaches the program is what the
    /// person types or clicks in the window, and the terminal's own answers to the program's
    /// queries, as in any terminal.
    ///
    /// The first full frame is the first frame SwiftTerm finishes drawing whose drawing began
    /// after the program's first output was parsed. SwiftTerm draws no frame while the program
    /// holds synchronized output (DECSET 2026), so that frame is never a half-written screen.
    /// When it finishes, the harness reads the monotonic clock, writes the screen to
    /// --dump-screen and then the time to --ready-file, each by writing a temporary file and
    /// renaming it, so a reader that sees the ready file finds the dump complete.
    ///
    /// It exits when the program exits, with the program's exit status (1 when a signal ended
    /// it), or on SIGTERM, which it passes on to the program before exiting with 143.
    @MainActor
    final class AttachRun: NSObject, LocalProcessTerminalViewDelegate, NSWindowDelegate {
        private let options: AttachOptions
        private var view: LocalProcessTerminalView?
        private let meter = FrameMeter()
        private let firstOutput = FirstOutput()
        private var wrote = false
        private var exitStatus: Int32?
        private var signalSource: DispatchSourceSignal?

        init(options: AttachOptions) {
            self.options = options
        }

        func run() async -> Int32 {
            let environment = ProcessInfo.processInfo.environment
            guard let executable = AttachOutput.resolveExecutable(options.command, path: environment["PATH"]) else {
                log("no executable \(options.command) on PATH")
                return 127
            }

            let terminalOptions = TerminalOptions(cols: options.cols, rows: options.rows)
            let view = LocalProcessTerminalView(frame: .zero, font: harnessFont(), options: terminalOptions)
            view.processDelegate = self
            self.view = view
            let window = makeWindow(for: view, title: "term-harness attach: \(options.command)")
            window.delegate = self

            // Frames are counted from the start; the first one that qualifies is the ready frame.
            meter.start(view: view, refreshRate: window.screen?.maximumFramesPerSecond ?? 60, countRefreshes: false)
            let firstOutput = self.firstOutput
            view.setProcessOutputHandler { firstOutput.mark() }
            let counter = meter.frames
            TerminalView.onFramePresented = { [weak self] in
                counter.record()
                // Core Graphics draws on the main thread, which is where this is called.
                guard Thread.isMainThread else { return }
                MainActor.assumeIsolated { self?.framePresented() }
            }

            // SIGTERM ends the program, then the harness.
            signal(SIGTERM, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.terminate() }
            }
            source.resume()
            signalSource = source

            view.startProcess(
                executable: executable, args: options.arguments,
                environment: AttachOutput.environment(from: environment),
                execName: nil, currentDirectory: FileManager.default.currentDirectoryPath)

            while exitStatus == nil {
                await pause(0.05)
            }
            // The program's last output may still be on its way to the screen: give the frame
            // that shows it a moment, so a short-lived program still gets its dump.
            if !wrote { _ = await waitUntil(timeout: 1) { self.wrote } }
            if !wrote { log("the program exited before the view drew its output; nothing written") }
            TerminalView.onFramePresented = nil
            meter.stop()
            return exitStatus ?? 1
        }

        /// Called at the end of each frame SwiftTerm draws.
        private func framePresented() {
            guard !wrote, let view, let outputAt = firstOutput.time else { return }
            // The frame must have begun after the output was parsed: a frame already being
            // drawn when it arrived shows the screen from before.
            guard let began = meter.periodStart, began > outputAt else { return }
            let readyAt = AttachOutput.monotonicNanoseconds()
            let snapshot = view.terminalStateSnapshot()
            let dump = AttachOutput.screenDump(
                rows: snapshot.visibleRows.map(\.text), cursorRow: snapshot.cursor.row, cursorColumn: snapshot.cursor.col)
            do {
                try AttachOutput.writeAtomically(dump, to: options.dumpScreen)
                try AttachOutput.writeAtomically(AttachOutput.readyFile(nanoseconds: readyAt), to: options.readyFile)
            } catch {
                log("cannot write the dump or the ready file: \(error)")
            }
            wrote = true
        }

        private func terminate() {
            guard exitStatus == nil else { return }
            log("SIGTERM: ending \(options.command)")
            view?.terminate()
            Task { @MainActor in
                // The program has two seconds to go; the harness exits either way.
                _ = await waitUntil(timeout: 2) { self.exitStatus != nil }
                TerminalView.onFramePresented = nil
                exit(143)
            }
        }

        // MARK: NSWindowDelegate

        func windowWillClose(_ notification: Notification) {
            // Closing the window ends the program, as closing a terminal window does.
            view?.terminate()
        }

        // MARK: LocalProcessTerminalViewDelegate

        func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

        func processTerminated(source: TerminalView, exitCode: Int32?) {
            exitStatus = exitCode ?? 1
        }

        func processFailedToStart(source: TerminalView, error: LocalProcessError) {
            log("cannot start \(options.command): \(error)")
            exitStatus = 127
        }
    }

    /// When the program's first output was parsed, on `now()`'s clock. Set on SwiftTerm's
    /// parse thread, read on the main thread.
    final class FirstOutput: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Double?

        func mark() {
            let time = now()
            lock.lock()
            if value == nil { value = time }
            lock.unlock()
        }

        var time: Double? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }
#endif
