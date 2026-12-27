import AppKit
import CCDesign
import CCForMacUI
import CCTokens
import SwiftUI
import Testing
import os

/// Windows opened through the controller, keys pressed in them, and pictures drawn of them.
/// One at a time: they share the application, its activation policy and its key window. A
/// class, so that each test's end is marked as its start is.
@MainActor @Suite(.serialized) final class WindowTests {
    init() async {
        await TestApplication.prepare()
    }

    deinit {
        TestApplication.running = nil
    }

    /// Find…, Command-K, after Close in the File menu once the app has set it, once only, its
    /// target the app's (CC-24).
    @Test func findIsKeptInTheFileMenuOnceTheAppSetsIt() throws {
        let application = NSApplication.shared
        let saved = (menu: application.mainMenu, find: CCMainMenu.find)
        defer {
            application.mainMenu = saved.menu
            CCMainMenu.find = saved.find
        }
        application.mainMenu = NSMenu()
        CCMainMenu.find = nil
        CCMainMenu.keepFileMenu(in: application)
        #expect(CCMainMenu.hasClose(application.mainMenu) && !CCMainMenu.hasFind(application.mainMenu))

        let command = CCMenuCommand {}
        CCMainMenu.find = command
        CCMainMenu.keepFileMenu(in: application)
        CCMainMenu.keepFileMenu(in: application)
        let file = application.mainMenu?.items.first { $0.submenu?.title == "File" }?.submenu
        let items = file?.items ?? []
        #expect(items.map(\.title) == ["Close", "Find…"], "\(CCMainMenu.describe(application.mainMenu))")
        let find = try #require(items.last)
        #expect(CCMainMenu.hasFind(application.mainMenu))
        #expect(find.target === command && find.action == #selector(CCMenuCommand.run(_:)))
    }

    @Test func aWindowMakesTheAppRegularUntilTheLastOneCloses() async throws {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let controller = CCWindowController()

        let specimen = try #require(show(CCSpecimen.entry, with: controller))
        #expect(application.activationPolicy() == .regular)
        #expect(specimen.isVisible)
        #expect(specimen.contentView is NSHostingView<AnyView>)
        // Laid out, as a window is once the run loop turns, it keeps the screen's minimum below
        // the band at its top: its content view is the whole window, band and all (CC-16).
        await CCScreenRenderer.settle(for: .milliseconds(300))
        note("the specimen's window, laid out: \(sizes(of: specimen))")
        let minimum = CCSpecimen.screen.minimumSize
        let band = CCScreenWindow.band(of: specimen)
        #expect(band > 0, "\(sizes(of: specimen))")
        #expect(specimen.contentMinSize == CGSize(width: minimum.width, height: minimum.height + band), "\(sizes(of: specimen))")
        #expect(controller.openScreens == ["specimen"])
        // A regular app has an Edit menu, so text fields cut, copy and paste.
        #expect(CCMainMenu.hasEditShortcuts(application.mainMenu), "\(CCMainMenu.describe(application.mainMenu))")

        // Shown again, the same window comes forward.
        #expect(show(CCSpecimen.entry, with: controller) === specimen)

        // Regular while any window is open; an accessory once the last one closes.
        let canary = try #require(show(CCCanary.entry, with: controller))
        #expect(controller.openScreens == ["canary", "specimen"])
        CCScreenRenderer.nested { specimen.performClose(nil) }
        _ = await poll(within: waitLimit) { !specimen.isVisible }
        #expect(!specimen.isVisible)
        #expect(controller.openScreens == ["canary"])
        #expect(application.activationPolicy() == .regular)
        CCScreenRenderer.nested { canary.performClose(nil) }
        _ = await poll(within: waitLimit) { !canary.isVisible }
        #expect(controller.openScreens.isEmpty)
        #expect(application.activationPolicy() == .accessory)

        // Opened again after it closed: a new window, and regular again.
        let again = try #require(show(CCSpecimen.entry, with: controller))
        #expect(again !== specimen)
        #expect(application.activationPolicy() == .regular)
        CCScreenRenderer.nested { controller.closeAll() }
        #expect(application.activationPolicy() == .accessory)
    }

    @Test func tabMovesFocusAndReturnPressesTheDefaultButton() async throws {
        let controller = CCWindowController()
        let model = CCCanaryModel()
        let window = CCScreenRenderer.nested { controller.show(CCCanary.screen) { CCCanaryView(model: model) } }
        defer { CCScreenRenderer.nested { controller.closeAll() } }
        let keys = WindowKeys(window: window)

        let isKey = await keys.makeKey()
        try #require(isKey, "the canary's window never became key: \(keys.diagnosis)")
        // The title field has focus when the window opens.
        _ = await poll(within: waitLimit) { keys.focus.text == model.title }
        try #require(keys.focus.text == model.title, "\(keys.diagnosis)")
        #expect(keys.focus.element == "text field")

        await keys.press(.tab)
        #expect(keys.focus.element == "text field", "\(keys.diagnosis)")
        #expect(keys.focus.text == model.branch, "\(keys.diagnosis)")

        #expect(model.saves == 0)
        await keys.press(.return)
        _ = await poll(within: waitLimit) { model.saves > 0 }
        #expect(model.saves == 1, "Return did not press Save once: \(model.saves) saves; \(keys.diagnosis)")
    }

    @Test func aStateIsDrawnAt2xInSRGBOrRefusedOffA2xDisplay() async throws {
        let entry = CCSpecimen.entry
        let size = entry.screen.minimumSize
        let folder = try temporaryFolder()
        for theme in CCTheme.allCases {
            let window = CCScreenRenderer.window(entry.screen, theme: theme, size: size, content: entry.states[0].view())
            defer { CCScreenRenderer.nested { window.close() } }
            await CCScreenRenderer.settle(for: .milliseconds(400))
            let scale = window.backingScaleFactor
            guard scale == CGFloat(CCPicture.scale) else {
                // On a 1x display, as a CI runner's main display is, the renderer refuses the
                // window rather than put SwiftUI's 1x text into a 2x picture, and says why.
                note("\(theme): refused at \(scale)x, on \(window.screen?.localizedName ?? "no display")")
                do {
                    _ = try CCScreenRenderer.draw(window, size: size)
                    Issue.record("\(theme): drew a window that draws at \(scale)x")
                } catch let error as CCPictureError {
                    #expect(error.description.contains("draws at \(scale)x"), "\(error)")
                    #expect(error.description.contains("not \(CCPicture.scale)x"), "\(error)")
                }
                continue
            }
            note("\(theme): drawn at \(scale)x, on \(window.screen?.localizedName ?? "no display")")
            let picture = try CCScreenRenderer.draw(window, size: size)
            #expect(picture.pixelWidth == Int(size.width) * 2)
            #expect(picture.pixelHeight == Int(size.height) * 2)
            #expect(picture.image.colorSpace?.name == CGColorSpace.sRGB)
            let pixels = try #require(CCPixels(picture.image))
            #expect(!pixels.isFlat)
            // The page's canvas, in the corner, where the page draws nothing else.
            let corner = pixels.color(x: pixels.width - 4, y: pixels.height - 4)
            let canvas = CCColorToken.canvas.value[theme]
            #expect(similar(corner, canvas), "\(theme): \(corner), not the canvas \(canvas)")

            // Written and read back, it passes the check RenderScreens makes of every file.
            let spec = CCPictureSpec(
                screen: entry.screen.id, state: entry.states[0].name, theme: theme, size: CCPictureSpec.minimum,
                points: size)
            try picture.write(to: folder.appendingPathComponent(spec.file))
            #expect(CCPictureCheck.problem(with: spec, in: folder) == nil)
        }
        // A window per picture, closed once it is drawn.
        #expect(!NSApplication.shared.windows.contains { $0.isVisible && $0.identifier?.rawValue == entry.screen.id })
    }

    @Test func theRendererRefusesAWindowOfAnotherSize() throws {
        let window = CCScreenRenderer.window(
            CCCanary.screen, theme: .light, size: CCCanary.screen.minimumSize, content: Color.clear)
        defer { CCScreenRenderer.nested { window.close() } }
        let wrong = CGSize(width: CCCanary.screen.minimumSize.width + 1, height: CCCanary.screen.minimumSize.height)
        do {
            _ = try CCScreenRenderer.draw(window, size: wrong)
            Issue.record("drew a window whose content is not the size asked for")
        } catch let error as CCPictureError {
            // The size comes first, on a display of any scale.
            #expect(error.description.contains("points, not \(wrong.width)x"), "\(error)")
        }
    }

    // MARK: - CC-77

    /// Settings…, Command-comma, in the app menu once the app has set it, after About and its
    /// line, once only, its target the app's; and an item that answers Command-comma already, as
    /// the Settings item SwiftUI makes, runs the app's command rather than sit beside a second.
    @Test func settingsIsKeptInTheAppMenuOnceTheAppSetsIt() throws {
        let application = NSApplication.shared
        let saved = (menu: application.mainMenu, find: CCMainMenu.find, settings: CCMainMenu.settings)
        defer {
            application.mainMenu = saved.menu
            CCMainMenu.find = saved.find
            CCMainMenu.settings = saved.settings
        }
        let app = NSMenu(title: "CC")
        app.addItem(NSMenuItem(title: "About CC", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""))
        app.addItem(.separator())
        app.addItem(NSMenuItem(title: "Quit CC", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        let appItem = NSMenuItem(title: "CC", action: nil, keyEquivalent: "")
        appItem.submenu = app
        let menu = NSMenu()
        menu.addItem(appItem)
        application.mainMenu = menu
        CCMainMenu.find = nil
        CCMainMenu.settings = nil
        CCMainMenu.keepFileMenu(in: application)
        #expect(!CCMainMenu.hasSettings(application.mainMenu))

        let command = CCMenuCommand {}
        CCMainMenu.settings = command
        CCMainMenu.keepFileMenu(in: application)
        CCMainMenu.keepFileMenu(in: application)
        let titles = app.items.map { $0.isSeparatorItem ? "-" : $0.title }
        #expect(titles == ["About CC", "-", "Settings…", "-", "Quit CC"], "\(CCMainMenu.describe(application.mainMenu))")
        let settings = try #require(app.items.first { $0.title == "Settings…" })
        #expect(CCMainMenu.hasSettings(application.mainMenu))
        #expect(settings.keyEquivalent == "," && settings.target === command && settings.action == #selector(CCMenuCommand.run(_:)))

        // SwiftUI's own Settings item, which opens nothing in an app without a Settings scene.
        let theirs = NSMenuItem(title: "Settings…", action: Selector(("showSettingsWindow:")), keyEquivalent: ",")
        app.removeItem(settings)
        app.insertItem(theirs, at: 2)
        CCMainMenu.keepFileMenu(in: application)
        #expect(app.items.filter { $0.keyEquivalent == "," }.count == 1)
        #expect(theirs.target === command && theirs.action == #selector(CCMenuCommand.run(_:)))
    }
}

/// Shows a catalog entry through the controller, which brings the app forward, in an
/// activation of the run loop of its own.
@MainActor
private func show(_ entry: CCCatalogEntry, with controller: CCWindowController) -> NSWindow? {
    CCScreenRenderer.nested { controller.show(entry) }
}

/// A line in the test log, for a run that needs reading.
private func note(_ line: String) {
    FileHandle.standardError.write(Data("WindowTests: \(line)\n".utf8))
}

/// A window's sizes and minimums, and its display's, in points, for a run that needs reading.
@MainActor
private func sizes(of window: NSWindow) -> String {
    let display = window.screen.map {
        "\($0.localizedName), visible \($0.visibleFrame.size), at \($0.backingScaleFactor)x"
    }
    return "content \(window.contentLayoutRect.size), its minimum \(window.contentMinSize); "
        + "frame \(window.frame.size), its minimum \(window.minSize); on \(display ?? "no display")"
}

/// The application, as a test process has it: AppKit's, without a run loop of its own. Its
/// main loop is the async `main`'s, and the process exits with status 0 if that loop
/// returns or AppKit terminates it. So the delegate refuses to terminate; every call that
/// can stop the loop runs in an activation of its own (``CCScreenRenderer/nested(_:)``);
/// ``MainLoopHold`` keeps the async `main`'s loop under activations of its own from before
/// the shared application exists, so that no stop, from a block on the main queue or an
/// event, can end it; an exit during a window test fails the process;
/// ``MainThreadWatchdog`` ends a process whose main thread stops answering, with its stack;
/// and CI requires the run's summary line.
@MainActor
enum TestApplication {
    private static var prepared = false
    private static let delegate = TestApplicationDelegate()

    /// The window test that is running, if one is: named if the process exits during it.
    nonisolated(unsafe) static var running: String?

    /// Marks the test that runs from now on, and once for the process: makes an exit during
    /// a window test a failure, starts the watchdog, waits for ``MainLoopHold``, and only then
    /// makes the shared application and finishes launching it.
    ///
    /// The hold comes first because AppKit can stop the main run loop as soon as the
    /// application exists, and a stop that comes before the hold ends the async `main`'s own
    /// activation, and the process with it. So it did in one CI run, where the first window
    /// test brought the app forward before the hold had started.
    static func prepare() async {
        running = Test.current?.name
        guard !prepared else { return }
        prepared = true
        atexit(reportExitDuringWindowTest)
        MainThreadWatchdog.start()
        let isHeld = await MainLoopHold.started()
        let application = NSApplication.shared
        application.delegate = delegate
        application.finishLaunching()
        note("the shared application is made and finishes launching \(isHeld ? "inside the hold" : "without a hold")")
    }
}

/// Names the window test that was running, with the stack, when the process exits during
/// one, and makes the exit a failure: a test that did not finish has not passed, whatever
/// status the exit was given. `_exit`, because an atexit handler must not call `exit`.
private func reportExitDuringWindowTest() {
    guard let test = TestApplication.running else { return }
    let stack = Thread.callStackSymbols.joined(separator: "\n")
    FileHandle.standardError.write(Data("CCForMacUITests: the process exits while \(test) runs:\n\(stack)\n".utf8))
    fflush(nil)
    _exit(EXIT_FAILURE)
}

/// Keeps the async `main`'s run loop from ever being the activation a stop ends.
///
/// A stop of the main run loop ends its innermost activation. In a test process, while the
/// main actor waits, that is the async `main`'s own, whose end is the process's, with status
/// 0, and a stop can come then: from a block AppKit puts on the main queue, or from an event
/// macOS hands on, which that loop runs. From before the first window test makes the
/// shared application, the hold runs the loop in activations of its own, one after another,
/// until the process exits: the main queue's blocks run in them, a stop ends one of them,
/// and the next starts. Each stop taken up this way is logged, with the window test that
/// was running. The first window test waits for the hold in ``started()``: a test that went
/// on while the hold was only asked for could bring the app forward, and the stop that
/// follows could end the async `main`'s own activation before the hold began.
///
/// The hold must start in the async `main`'s own activation, between two of the main
/// queue's blocks. An activation that starts inside one of them, as the tests' own do,
/// runs no other block of the main queue: held there, the main actor would never run
/// again, and the process would hang. So a timer starts it, which fires in any activation,
/// and starts the hold only where no activation that began after the hold was asked for
/// is running: in the async `main`'s, outside the main queue's blocks, which run in
/// activations that begin inside them. A timer, not a block put on the loop: a block that
/// never returns keeps back the blocks put on with it, and a timer keeps back no other
/// timer. Before it holds, it checks: it puts a block on the main queue and runs the loop
/// in an activation of its own until the block runs, for half a second at most. If the
/// block does not run, there is no hold, and the log says so.
enum MainLoopHold {
    /// How long one activation runs if nothing stops it: as long as `CFRunLoopRun`'s.
    private static let activation: CFTimeInterval = 1.0e10
    /// How long the check waits for a block on the main queue to run.
    private static let check: CFTimeInterval = 0.5
    /// How long the window tests wait for the hold before they go on without it.
    private static let patience: CFTimeInterval = 30
    nonisolated(unsafe) private static var isStarted = false
    /// The activations of the main run loop that began since the hold was asked for and have
    /// not ended. Changed on the main thread only, by the loop's observer.
    nonisolated(unsafe) private static var depth = 0
    /// Whether the window tests no longer wait: the hold holds the loop, or will not.
    /// Changed on the main thread only.
    nonisolated(unsafe) private static var isSettled = false
    /// Whether the hold holds the loop. Changed on the main thread only.
    nonisolated(unsafe) private static var isHeld = false
    /// The window tests that wait for the hold. Changed on the main thread only.
    nonisolated(unsafe) private static var waiting: [CheckedContinuation<Bool, Never>] = []

    /// Asks for the hold, and returns once it holds the async `main`'s loop, with true, or
    /// once it is clear that it does not, with false, which the log explains. A test that
    /// waits here goes on in the hold's first activation, as soon as the hold begins.
    @MainActor static func started() async -> Bool {
        if isSettled { return isHeld }
        return await withCheckedContinuation { continuation in
            waiting.append(continuation)
            start()
        }
    }

    /// Lets the window tests that wait for the hold go on. Each goes on when the main queue
    /// next runs its blocks: in the hold's first activation, when the hold is about to begin.
    private static func settle(held: Bool) {
        isSettled = true
        isHeld = held
        let resumed = waiting
        waiting = []
        for continuation in resumed {
            continuation.resume(returning: held)
        }
    }

    /// Called by main-actor code, on the main thread. Not isolated to the main actor itself,
    /// so that its closures, which the run loop calls, are not either.
    private static func start() {
        guard !isStarted else { return }
        isStarted = true
        let main = CFRunLoopGetMain()
        let activities = CFRunLoopActivity.entry.rawValue | CFRunLoopActivity.exit.rawValue
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, 0) { _, activity in
            depth += activity == .entry ? 1 : -1
        }
        CFRunLoopAddObserver(main, observer, .commonModes)
        let asked = CFAbsoluteTimeGetCurrent()
        var waitIsLogged = false
        let timer = CFRunLoopTimerCreateWithHandler(nil, asked, 0.05, 0, 0) { timer in
            guard depth == 0 else {
                if !waitIsLogged, CFAbsoluteTimeGetCurrent() - asked > patience {
                    waitIsLogged = true
                    note(
                        "no hold yet, \(Int(patience)) s after it was asked for: \(depth) activations of the loop "
                            + "begun since then have not ended, and the window tests go on without it")
                    settle(held: false)
                }
                return
            }
            CFRunLoopTimerInvalidate(timer)
            CFRunLoopRemoveObserver(main, observer, .commonModes)
            guard mainQueueRunsHere() else {
                note("no hold: a block put on the main queue did not run within \(check) s in an activation of the loop started here")
                settle(held: false)
                return
            }
            settle(held: true)
            hold()
        }
        CFRunLoopAddTimer(main, timer, .defaultMode)
    }

    /// Whether the main queue's blocks run in an activation of the main run loop that starts
    /// here, as they do unless one of them is running below this frame.
    private static func mainQueueRunsHere() -> Bool {
        let ran = Flag()
        DispatchQueue.main.async { ran.isSet = true }
        let end = CFAbsoluteTimeGetCurrent() + check
        while !ran.isSet, CFAbsoluteTimeGetCurrent() < end {
            _ = CFRunLoopRunInMode(.defaultMode, 0.05, true)
        }
        return ran.isSet
    }

    private static func hold() {
        note("the async main's run loop is held from here on, while \(TestApplication.running ?? "no window test") runs")
        while true {
            switch CFRunLoopRunInMode(.defaultMode, activation, false) {
            case .stopped:
                note("took up a stop of the main run loop while \(TestApplication.running ?? "no window test") ran")
            case .finished:
                // The loop has nothing left to run, which the main loop always has: let the
                // async `main`'s loop carry on.
                note("the main run loop has nothing to run")
                return
            default:
                continue
            }
        }
    }
}

/// A flag set and read on the main thread.
private final class Flag: @unchecked Sendable {
    var isSet = false
}

/// Ends a test process whose main thread has not run a block of the main queue for a minute
/// and a half, as a hung run loop does: it names the window test that was running, prints
/// the main thread's stack, and exits with a failure, rather than leave CI to time the step
/// out with nothing said. Every wait of the tests' lets the main queue run in a moment.
enum MainThreadWatchdog {
    private static let limit: TimeInterval = 90
    private static let lastAnswer = OSAllocatedUnfairLock(initialState: Date())
    nonisolated(unsafe) private static var mainThread: pthread_t?
    nonisolated(unsafe) private static var timer: DispatchSourceTimer?
    /// Room for the main thread's stack, made before it is needed: a signal handler should
    /// not allocate.
    nonisolated(unsafe) private static let frames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 128)

    /// Called by main-actor code, on the main thread. Not isolated to the main actor itself,
    /// so that its timer's handler, which runs on another queue, is not either.
    static func start() {
        guard timer == nil else { return }
        mainThread = pthread_self()
        // Sent to the main thread, which prints its own stack.
        signal(SIGUSR2) { _ in
            let count = backtrace(MainThreadWatchdog.frames, 128)
            backtrace_symbols_fd(MainThreadWatchdog.frames, count, STDERR_FILENO)
        }
        let source = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
        source.schedule(deadline: .now() + 5, repeating: 5)
        source.setEventHandler {
            DispatchQueue.main.async { lastAnswer.withLock { $0 = Date() } }
            let silence = Date().timeIntervalSince(lastAnswer.withLock { $0 })
            guard silence > limit, let mainThread else { return }
            note(
                "the main thread has run no block of the main queue for \(Int(silence)) s, while "
                    + "\(TestApplication.running ?? "no window test") ran: its stack follows, and the process exits")
            pthread_kill(mainThread, SIGUSR2)
            usleep(500_000)
            fflush(nil)
            _exit(EXIT_FAILURE)
        }
        source.resume()
        timer = source
    }
}

/// Keeps a test process alive when AppKit is asked to quit it, and says who asked.
@MainActor
final class TestApplicationDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let stack = Thread.callStackSymbols.joined(separator: "\n")
        FileHandle.standardError.write(Data("CCForMacUITests: AppKit was asked to quit the test process:\n\(stack)\n".utf8))
        return .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }
}

/// A new, empty folder of this test run's own.
func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "CCForMacUITests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

/// Whether two colours are within a step or two of each other, channel by channel.
func similar(_ a: CCRGBA, _ b: CCRGBA, within steps: Int = 3) -> Bool {
    abs(Int(a.red) - Int(b.red)) <= steps && abs(Int(a.green) - Int(b.green)) <= steps
        && abs(Int(a.blue) - Int(b.blue)) <= steps && abs(a.alpha - b.alpha) <= Double(steps) / 255
}
