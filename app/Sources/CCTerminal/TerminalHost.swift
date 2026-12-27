import AppKit
import CCDesign
import CCStudioModel
import CCTokens
import SwiftTerm
import os

// The terminal of one attach (CC-61). SwiftTerm draws it and reads the person's keys; the
// attach the core named runs in SwiftTerm's local process, under a pseudo-terminal. The view
// hosts SwiftTerm's plain TerminalView, and not the view SwiftTerm pairs with a local process,
// because that one answers a session's clipboard read with the person's clipboard and opens
// the links a session prints: herdr-core 0.1.23 hands the viewer that types a session's
// clipboard read, and sends the session the answer.
//
// What reaches the attach is one call, `TerminalLink.send`, which passes on unchanged what
// SwiftTerm hands it: the person's keys and paste, and SwiftTerm's own answers to what the
// attach asks of the terminal it runs in (its colours, its size, whether it has the focus).
// The view sends nothing of its own, reports no mouse, answers no clipboard read and opens
// no link; and the wheel over a fullscreen program's screen, which SwiftTerm would send as
// arrow keys, goes no further. tools/guards/no-typing holds this folder to that.

extension SessionTerminal {
    /// Whether a session's terminal has the keyboard in `window`: its view, or a view inside it,
    /// is the window's first responder. The person's keys are then the session's, Escape and
    /// Return among them; a window keeps only its own shortcuts with ⌘.
    @MainActor public static func hasKeyboard(in window: NSWindow?) -> Bool {
        guard let responder = window?.firstResponder as? NSView else { return false }
        return sequence(first: responder, next: { $0.superview }).contains { $0 is TerminalHost }
    }
}

/// The terminal of one attach: SwiftTerm's view, at the session's size until the place changes
/// size, then filling it.
@MainActor
final class TerminalHost: NSView {
    let launch: TerminalLaunch
    /// The attach ended, with its exit status: nil when a signal ended it.
    var onEnded: (@MainActor (Int32?) -> Void)?
    /// The attach did not start.
    var onFailedToStart: (@MainActor () -> Void)?
    /// The window closed, and the attach with it.
    var onWindowClose: (@MainActor () -> Void)?

    private let terminalView: SessionTerminalView
    private let process: LocalProcess
    private let output: TerminalOutput
    private let link: TerminalLink
    private let events: TerminalEvents
    /// The frame that holds the session's own size in cells, measured once the view is in a
    /// window, at its scale: nil until then, and when herdr-core gave no size.
    private var sessionFrame: CGSize?
    private var fit = TerminalFit()
    private var started = false
    private var stopped = false
    /// The wheel's monitor, while a window holds the view (``keepsWheel(_:)``).
    private var wheel: Any?

    init(launch: TerminalLaunch) {
        self.launch = launch
        // The session's own size, so that attaching resizes nothing; links shown as text, and
        // no screen read back by a checksum.
        let options = TerminalOptions(
            cols: launch.size?.cols ?? TerminalOptions.default.cols, rows: launch.size?.rows ?? TerminalOptions.default.rows,
            enableOsc8Hyperlinks: false, enableRectangularAreaChecksum: false)
        let view = SessionTerminalView(frame: .zero, font: CCTextStyle.mono.nsFont, options: options)
        terminalView = view
        let events = TerminalEvents()
        self.events = events
        let dimensions = view.terminalDimensions
        output = TerminalOutput(screen: view.feedSender, events: events, cols: dimensions.cols, rows: dimensions.rows)
        process = LocalProcess(delegate: output, dispatchQueue: .main, directDelivery: true)
        link = TerminalLink(process: process, output: output)
        super.init(frame: .zero)
        view.terminalDelegate = link
        // Only keys and paste: a click selects text, and reaches no session.
        view.allowMouseReporting = false
        view.setAccessibilityLabel("The session's terminal")
        // Tab is the session's, as in any terminal: ⌘[ leaves the page, and the terminal with it.
        view.setAccessibilityHelp("Tab and Escape go to the session. Command-[ goes back from the page.")
        addSubview(view)
        applyColors()
        events.ended = { [weak self] status in
            guard let self, !self.stopped else { return }
            self.stopped = true
            self.onEnded?(status)
        }
        events.failed = { [weak self] in
            guard let self, !self.stopped else { return }
            self.stopped = true
            self.onFailedToStart?()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("TerminalHost is made in code")
    }

    /// Starts the attach: exactly the launch, under a pseudo-terminal of the terminal's size,
    /// with its environment and nothing of the app's, its descriptors included.
    func start() {
        guard !started else { return }
        started = true
        InheritedDescriptors.closeOnExec()
        process.startProcess(
            executable: launch.program, args: launch.arguments, environment: launch.environment, execName: launch.argv0,
            currentDirectory: launch.directory)
    }

    /// Ends the attach, if it runs. The session runs on in herdr-core.
    func stop() {
        guard started, !stopped else { return }
        stopped = true
        process.terminate()
    }

    override func layout() {
        super.layout()
        placeTerminal()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        placeTerminal()
    }

    private func placeTerminal() {
        // A view of no size keeps the size its options give: the frame that holds it, in cells
        // of the window's scale.
        if sessionFrame == nil, launch.size != nil, window != nil, !fit.fills {
            sessionFrame = terminalView.getOptimalFrameSize().size
        }
        let frame = fit.frame(in: bounds.size, session: sessionFrame)
        if terminalView.frame != frame { terminalView.frame = frame }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        let center = NotificationCenter.default
        if let window { center.removeObserver(self, name: NSWindow.willCloseNotification, object: window) }
        if let newWindow {
            center.addObserver(self, selector: #selector(windowWillClose(_:)), name: NSWindow.willCloseNotification, object: newWindow)
        }
        if newWindow == nil {
            stopWheel()
        } else if wheel == nil {
            startWheel()
        }
    }

    /// Hears the wheel before SwiftTerm does. AppKit calls a local monitor on the main thread,
    /// as it hands each event on.
    private func startWheel() {
        wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let scroll = TerminalScroll(event)
            return MainActor.assumeIsolated {
                self?.keepsWheel(scroll.event) == true ? TerminalScroll(nil) : scroll
            }.event
        }
    }

    private func stopWheel() {
        if let wheel { NSEvent.removeMonitor(wheel) }
        wheel = nil
    }

    /// Whether a wheel event goes no further: it is over this terminal while the session shows
    /// its alternate screen, a fullscreen program's, where SwiftTerm would send the session an
    /// arrow key for each line. Elsewhere the wheel scrolls the terminal's own lines, and sends
    /// nothing.
    private func keepsWheel(_ event: NSEvent?) -> Bool {
        guard let event, let window, event.window === window, terminalView.showsAlternateScreen else { return false }
        return terminalView.bounds.contains(terminalView.convert(event.locationInWindow, from: nil))
    }

    /// Closing the window ends the attach; the session runs on in herdr-core, and the place,
    /// opened again, attaches again.
    @objc private func windowWillClose(_ notification: Notification) {
        stop()
        onWindowClose?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    /// The tokens' colours, as the appearance resolves them now: SwiftTerm keeps the values.
    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            terminalView.nativeBackgroundColor = CCNSColor.bgSolid.usingColorSpace(.sRGB) ?? CCNSColor.bgSolid
            terminalView.nativeForegroundColor = CCNSColor.textPrimary.usingColorSpace(.sRGB) ?? CCNSColor.textPrimary
            terminalView.caretColor = CCNSColor.primary.usingColorSpace(.sRGB) ?? CCNSColor.primary
            terminalView.selectedTextBackgroundColor = CCNSColor.primarySoft.usingColorSpace(.sRGB) ?? CCNSColor.primarySoft
        }
    }
}

/// SwiftTerm's view, which keeps whether the session shows its alternate screen, a fullscreen
/// program's: there SwiftTerm turns the wheel into arrow keys, which the host keeps from it.
final class SessionTerminalView: TerminalView {
    private let alternate = OSAllocatedUnfairLock(initialState: false)

    /// Whether the session shows its alternate screen now.
    nonisolated var showsAlternateScreen: Bool {
        alternate.withLock { $0 }
    }

    /// SwiftTerm tells it of each change of screen, and of a reset, on whichever thread reads
    /// what the attach wrote.
    nonisolated override func bufferActivated(source: Terminal) {
        super.bufferActivated(source: source)
        let isAlternate = source.isCurrentBufferAlternate
        alternate.withLock { $0 = isAlternate }
    }
}

/// A wheel event on its way through the host's monitor, which AppKit runs on the main thread.
struct TerminalScroll: @unchecked Sendable {
    let event: NSEvent?

    init(_ event: NSEvent?) {
        self.event = event
    }
}

/// What the attach tells the host, on the main actor.
@MainActor
final class TerminalEvents {
    var ended: (@MainActor (Int32?) -> Void)?
    var failed: (@MainActor () -> Void)?
}

/// SwiftTerm's view's delegate: the one way to the attach, and nothing the view does on its own.
@MainActor
final class TerminalLink: TerminalViewDelegate {
    let process: LocalProcess
    let output: TerminalOutput

    init(process: LocalProcess, output: TerminalOutput) {
        self.process = process
        self.output = output
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) { process.send(data: data) }

    func clipboardRead(source: TerminalView) -> Data? { nil }

    /// A session's link is text: the app opens no link from a terminal.
    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {}

    /// The place changed size: the attach's terminal follows, and herdr-core resizes the session.
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        output.resize(cols: newCols, rows: newRows)
        var size = output.getWindowSize()
        _ = process.updateWindowSize(&size)
    }

    func setTerminalTitle(source: TerminalView, title: String) {}

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func scrolled(source: TerminalView, position: Double) {}

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

/// The local process's delegate, on its own threads: what the attach wrote goes to the screen,
/// and its end to the host.
final class TerminalOutput: LocalProcessDelegate, Sendable {
    private struct Cells: Sendable {
        var cols: UInt16
        var rows: UInt16
    }

    private let screen: TerminalFeedSender
    private let events: TerminalEvents
    private let cells: OSAllocatedUnfairLock<Cells>

    init(screen: TerminalFeedSender, events: TerminalEvents, cols: Int, rows: Int) {
        self.screen = screen
        self.events = events
        cells = OSAllocatedUnfairLock(initialState: Cells(cols: Self.side(cols), rows: Self.side(rows)))
    }

    private static func side(_ count: Int) -> UInt16 {
        UInt16(clamping: max(1, count))
    }

    func resize(cols: Int, rows: Int) {
        cells.withLock { $0 = Cells(cols: Self.side(cols), rows: Self.side(rows)) }
    }

    func dataReceived(slice: ArraySlice<UInt8>) { screen.feed(byteArray: slice) }

    func getWindowSize() -> winsize {
        let now = cells.withLock { $0 }
        return winsize(ws_row: now.rows, ws_col: now.cols, ws_xpixel: 0, ws_ypixel: 0)
    }

    func processTerminated(_ source: LocalProcess, exitCode: Int32?) {
        let events = events
        Task { @MainActor in events.ended?(exitCode) }
    }

    func processFailedToStart(_ source: LocalProcess, error: LocalProcessError) {
        let events = events
        Task { @MainActor in events.failed?() }
    }
}
