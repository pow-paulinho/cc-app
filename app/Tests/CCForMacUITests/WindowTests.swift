import AppKit
import CCDesign
import CCForMacUI
import CCTokens
import SwiftUI
import Testing

/// Windows opened through the controller, keys pressed in them, and pictures drawn of them.
/// One at a time: they share the application, its activation policy and its key window.
@MainActor @Suite(.serialized) struct WindowTests {
    init() {
        TestApplication.prepare()
    }

    @Test func aWindowMakesTheAppRegularUntilTheLastOneCloses() async throws {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let controller = CCWindowController()

        let specimen = try #require(controller.show(CCSpecimen.entry))
        #expect(application.activationPolicy() == .regular)
        #expect(specimen.isVisible)
        #expect(specimen.contentView is NSHostingView<AnyView>)
        #expect(specimen.contentMinSize == CCSpecimen.screen.minimumSize)
        #expect(controller.openScreens == ["specimen"])
        // A regular app has an Edit menu, so text fields cut, copy and paste.
        #expect(CCMainMenu.hasEditShortcuts(application.mainMenu), "\(CCMainMenu.describe(application.mainMenu))")

        // Shown again, the same window comes forward.
        #expect(controller.show(CCSpecimen.entry) === specimen)

        // Regular while any window is open; an accessory once the last one closes.
        let canary = try #require(controller.show(CCCanary.entry))
        #expect(controller.openScreens == ["canary", "specimen"])
        specimen.performClose(nil)
        _ = await poll(within: .seconds(2)) { !specimen.isVisible }
        #expect(!specimen.isVisible)
        #expect(controller.openScreens == ["canary"])
        #expect(application.activationPolicy() == .regular)
        canary.performClose(nil)
        _ = await poll(within: .seconds(2)) { !canary.isVisible }
        #expect(controller.openScreens.isEmpty)
        #expect(application.activationPolicy() == .accessory)

        // Opened again after it closed: a new window, and regular again.
        let again = try #require(controller.show(CCSpecimen.entry))
        #expect(again !== specimen)
        #expect(application.activationPolicy() == .regular)
        controller.closeAll()
        #expect(application.activationPolicy() == .accessory)
    }

    @Test func tabMovesFocusAndReturnPressesTheDefaultButton() async throws {
        let controller = CCWindowController()
        let model = CCCanaryModel()
        let window = controller.show(CCCanary.screen) { CCCanaryView(model: model) }
        defer { controller.closeAll() }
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

    @Test func aStateIsDrawnAt2xInSRGBInEachTheme() async throws {
        let entry = CCSpecimen.entry
        let size = entry.screen.minimumSize
        let folder = try temporaryFolder()
        for theme in CCTheme.allCases {
            let picture = try await CCScreenRenderer.render(
                entry, state: entry.states[0], theme: theme, size: size, settle: .milliseconds(400))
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
        defer { window.close() }
        let wrong = CGSize(width: CCCanary.screen.minimumSize.width + 1, height: CCCanary.screen.minimumSize.height)
        #expect(throws: CCPictureError.self) { try CCScreenRenderer.draw(window, size: wrong) }
    }
}

/// The application, as a test process has it: AppKit's, without a run loop of its own.
@MainActor
enum TestApplication {
    private static var prepared = false

    /// Makes the shared application and finishes launching it, once.
    static func prepare() {
        guard !prepared else { return }
        prepared = true
        NSApplication.shared.finishLaunching()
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
