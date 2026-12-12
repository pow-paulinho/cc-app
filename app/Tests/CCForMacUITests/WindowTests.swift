import AppKit
import CCDesign
import CCForMacUI
import CCTokens
import SwiftUI
import Testing

/// Windows opened through the controller, keys pressed in them, and pictures drawn of them.
/// One at a time: they share the application, its activation policy and its key window. A
/// class, so that each test's end is marked as its start is.
@MainActor @Suite(.serialized) final class WindowTests {
    init() {
        TestApplication.prepare()
    }

    deinit {
        TestApplication.running = nil
    }

    @Test func aWindowMakesTheAppRegularUntilTheLastOneCloses() async throws {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let controller = CCWindowController()

        let specimen = try #require(show(CCSpecimen.entry, with: controller))
        #expect(application.activationPolicy() == .regular)
        #expect(specimen.isVisible)
        #expect(specimen.contentView is NSHostingView<AnyView>)
        #expect(specimen.contentMinSize == CCSpecimen.screen.minimumSize)
        #expect(controller.openScreens == ["specimen"])
        // A regular app has an Edit menu, so text fields cut, copy and paste.
        #expect(CCMainMenu.hasEditShortcuts(application.mainMenu), "\(CCMainMenu.describe(application.mainMenu))")

        // Shown again, the same window comes forward.
        #expect(show(CCSpecimen.entry, with: controller) === specimen)

        // Regular while any window is open; an accessory once the last one closes.
        let canary = try #require(show(CCCanary.entry, with: controller))
        #expect(controller.openScreens == ["canary", "specimen"])
        CCScreenRenderer.nested { specimen.performClose(nil) }
        _ = await poll(within: .seconds(2)) { !specimen.isVisible }
        #expect(!specimen.isVisible)
        #expect(controller.openScreens == ["canary"])
        #expect(application.activationPolicy() == .regular)
        CCScreenRenderer.nested { canary.performClose(nil) }
        _ = await poll(within: .seconds(2)) { !canary.isVisible }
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
        _ = await poll(within: .seconds(3)) { keys.focus.text == model.title }
        try #require(keys.focus.text == model.title, "\(keys.diagnosis)")
        #expect(keys.focus.element == "text field")

        await keys.press(.tab)
        #expect(keys.focus.element == "text field", "\(keys.diagnosis)")
        #expect(keys.focus.text == model.branch, "\(keys.diagnosis)")

        #expect(model.saves == 0)
        await keys.press(.return)
        #expect(model.saves == 1, "Return did not press Save: \(keys.diagnosis)")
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

/// The application, as a test process has it: AppKit's, without a run loop of its own. Its
/// main loop is the async `main`'s, and the process exits with status 0 if that loop
/// returns or AppKit terminates it. So the delegate refuses to terminate; every call that
/// can stop the loop runs in an activation of its own (``CCScreenRenderer/nested(_:)``);
/// ``MainLoopHold`` keeps the async `main`'s loop under activations of the tests' own from
/// the first window test on, for a stop that comes later, from a block on the main queue;
/// an exit during a window test fails the process; and CI requires the run's summary line.
@MainActor
enum TestApplication {
    private static var prepared = false
    private static let delegate = TestApplicationDelegate()

    /// The window test that is running, if one is: named if the process exits during it.
    nonisolated(unsafe) static var running: String?

    /// Makes the shared application and finishes launching it, once, and marks the test
    /// that runs from now on.
    static func prepare() {
        running = Test.current?.name
        guard !prepared else { return }
        prepared = true
        atexit(reportExitDuringWindowTest)
        let application = NSApplication.shared
        application.delegate = delegate
        application.finishLaunching()
        MainLoopHold.start()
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
/// 0, and a stop can come then: from a block AppKit puts on the main queue, which that loop
/// runs. From the first window test on, a block of the loop's runs the loop in activations
/// of the tests' own, one after another, until the process exits: the main queue's blocks
/// run in them, a stop ends one of them, and the next starts. Each stop taken up this way
/// is logged, with the window test that was running.
enum MainLoopHold {
    /// How long one activation runs if nothing stops it: as long as `CFRunLoopRun`'s.
    private static let activation: CFTimeInterval = 1.0e10
    nonisolated(unsafe) private static var isStarted = false

    @MainActor static func start() {
        guard !isStarted else { return }
        isStarted = true
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
            while true {
                switch CFRunLoopRunInMode(.defaultMode, activation, false) {
                case .stopped:
                    let test = TestApplication.running ?? "no window test"
                    FileHandle.standardError.write(
                        Data("CCForMacUITests: took up a stop of the main run loop while \(test) ran\n".utf8))
                case .finished:
                    // The loop has nothing left to run, which the main loop always has: let
                    // the async `main`'s loop carry on.
                    FileHandle.standardError.write(Data("CCForMacUITests: the main run loop has nothing to run\n".utf8))
                    return
                default:
                    continue
                }
            }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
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
