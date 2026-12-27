import AppKit
import CCDesign
import CCForMacUI
import CCTokens
import CoreGraphics
import Foundation
import ImageIO
import VirtualDisplay

// RenderScreens draws every entry of the catalog, in each of its states, in light and in
// dark, at the screen's minimum size and at 1440x960 points, into 2x sRGB PNGs, and writes
// index.json beside them. Each picture is the whole live window, captured with
// screencapture -l: the band at its top, with the window's buttons in it, over the screen
// at its size (CC-16). cacheDisplay, which drew them first, leaves out the focus ring, scroll
// bars that are always shown, SwiftUI's blur and the window's buttons. The windows open on a
// virtual display of RenderScreens' own at 2x, so that they draw at 2x on any Mac: a window
// draws at its display's scale, and a CI runner's display is 1x.
//
// It fails when the fonts do not resolve, when the virtual display cannot be made, and
// when a picture is missing, one flat colour, not 2x, off its ground in its margin, off its
// ground in the band at its top anywhere but the window's buttons, without those buttons
// inside the band, or, for a screen whose pictures show focus, taken while
// RenderScreens was not the active app with the window key. It never starts the core: it
// does not link CCCoreLink. It is a tool for CI and for the owner's Mac, never part of the
// app.
//
//   RenderScreens [--fonts <folder>] <output folder>
//   RenderScreens [--fonts <folder>] --live <screen> [--state <name>] [--theme light|dark]
//                 [--seconds <n>] [--cache-display <folder>]
//   RenderScreens [--fonts <folder>] --focus <output folder>
//
// The second form opens one state in its window at the screen's minimum size, on the
// virtual display, prints `window <window number> <picture file>`, and keeps the window
// open for a while (60 s unless --seconds says): tools/render/compare.sh captures that
// window with screencapture and puts the capture beside the picture. With --cache-display,
// it first draws the same window with cacheDisplay into that folder, as
// <picture>-cachedisplay.png, and prints `cachedisplay <file>`.
//
// The third form draws where keyboard focus is, which the catalog's pictures cannot show:
// CI draws them before it turns keyboard navigation on. With it on, it walks the focus
// through states of the Studio, its pages, the pairing view, the onboarding and Settings (`focusWalks`), each at
// its minimum size, light and dark: it takes the window as it opens, then presses Tab and
// takes the window after each press, round the window's controls once, until focus is back
// on the first, or for as many Tabs as the walk gives: <screen>-<state>-<theme>-focus-<n>.png,
// where n is the Tabs pressed. Each stop shows the design system's focus outline (CC-20): a
// walk is the keyboard's from the stop the window opens with, as RenderScreens tells the app's
// focus visibility, while the catalog's pictures show no outline round the focus a window
// gives as it opens, as the app shows none (CC-76). It says where focus was in each, and
// fails when the window was not key in the active app, when a Tab left focus where it was or
// on nothing, when focus lay outside the window, when the scroll view the control lies in
// cuts its outline, or when a round did not come back to its first stop within the Tabs its
// walk counts for it, or `roundLimit` where it counts none.

@MainActor
final class RenderScreensDelegate: NSObject, NSApplicationDelegate {
    private let arguments: [String]

    init(arguments: [String]) {
        self.arguments = arguments
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = self.arguments
        Task { @MainActor in
            exit(await RenderScreens.run(arguments))
        }
    }

    /// RenderScreens ends itself, with the status its pictures earn: AppKit is not to end it
    /// first, with 0.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        fail("AppKit was asked to quit RenderScreens before it had finished:\n" + Thread.callStackSymbols.joined(separator: "\n"))
        return .terminateCancel
    }
}

/// What the command line asks for.
struct Options {
    static let usage = """
        usage: RenderScreens [--fonts <folder>] <output folder>
               RenderScreens [--fonts <folder>] --live <screen> [--state <name>] [--theme light|dark] [--seconds <n>] [--cache-display <folder>]
               RenderScreens [--fonts <folder>] --focus <output folder>
        """

    /// The vendored fonts, from this file's place in the repository:
    /// app/Sources/RenderScreens/main.swift.
    static let vendoredFonts = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("vendor/design-system/fonts", isDirectory: true)

    var fonts = Options.vendoredFonts
    var output: URL?
    var live: String?
    var state: String?
    var theme = CCTheme.light
    var seconds = 60
    var cacheDisplay: URL?
    var focus: URL?

    init(_ arguments: [String]) throws {
        var rest = arguments[...]
        func value(_ flag: String) throws -> String {
            guard let value = rest.popFirst(), !value.hasPrefix("--") else { throw CCPictureError("\(flag) needs a value") }
            return value
        }
        while let argument = rest.popFirst() {
            switch argument {
            case "--fonts": fonts = try URL(fileURLWithPath: value(argument), isDirectory: true)
            case "--live": live = try value(argument)
            case "--state": state = try value(argument)
            case "--theme":
                let name = try value(argument)
                guard let theme = CCTheme(rawValue: name) else { throw CCPictureError("no theme \(name): light or dark") }
                self.theme = theme
            case "--seconds":
                let text = try value(argument)
                guard let seconds = Int(text), seconds > 0 else { throw CCPictureError("--seconds needs a whole number") }
                self.seconds = seconds
            case "--cache-display": cacheDisplay = try URL(fileURLWithPath: value(argument), isDirectory: true)
            case "--focus": focus = try URL(fileURLWithPath: value(argument), isDirectory: true)
            default:
                guard !argument.hasPrefix("--"), output == nil else { throw CCPictureError("unexpected \(argument)") }
                output = URL(fileURLWithPath: argument, isDirectory: true)
            }
        }
        guard [live != nil, output != nil, focus != nil].filter({ $0 }).count == 1 else {
            throw CCPictureError("give an output folder, --live <screen> or --focus <output folder>")
        }
        guard cacheDisplay == nil || live != nil else { throw CCPictureError("--cache-display goes with --live") }
    }
}

/// One line of index.json's files.
struct IndexFile: Codable {
    struct Size: Codable {
        let width: Int
        let height: Int
    }

    let file: String
    let screen: String
    let state: String
    let theme: String
    let size: String
    /// The screen's size, below the band.
    let points: Size
    /// The whole window's, band and all: what the picture shows.
    let window: Size
    /// The band at the window's top, where its buttons sit, in points.
    let band: Double
    let pixels: Size
    /// How the picture was taken: from the live window, or with cacheDisplay where that
    /// failed, which fails the run.
    let source: String
    /// The pixels a point the window drew at: its display's.
    let backingScale: Double
    /// Whether RenderScreens was the active app, and the window its key window, as the
    /// picture was taken: what a focused field, a default button and a selection need.
    let active: Bool
    let key: Bool
    /// The page's margin, as the picture has it: the screen's ground, the canvas or a sheet's
    /// bg-solid, if the colours came through as they are, and not where the screen draws
    /// across its margin, as the find panel's card's shadow does.
    let margin: String
}

/// index.json: what each picture is, and how all of them were drawn.
struct PictureIndex: Codable {
    let renderer: String
    let scale: Int
    let colorSpace: String
    let macOS: String
    /// The Mac's main display and the modes it offers, as RenderScreens found them.
    let mainDisplay: String
    /// The virtual display the windows opened on.
    let display: String
    let files: [IndexFile]
}

@MainActor
enum RenderScreens {
    static func run(_ arguments: [String]) async -> Int32 {
        let options: Options
        do {
            options = try Options(arguments)
        } catch {
            fail("\(error)\n\(Options.usage)")
            return 2
        }

        // Every face of Plus Jakarta Sans must resolve to its vendored file: a picture drawn
        // in a fallback font would show a screen nobody will see.
        let fonts = await CCFontRegistry.register(fontsIn: options.fonts)
        guard fonts.isComplete else {
            for face in fonts.missing {
                fail("\(face.postScriptName) does not resolve after registering the fonts in \(options.fonts.path)")
            }
            for error in fonts.errors {
                fail(error)
            }
            return 1
        }
        say("RenderScreens on macOS \(macOSVersion)")
        say("fonts: registered \(fonts.resolved.map(\.postScriptName).joined(separator: ", ")) from \(options.fonts.path)")
        let mainDisplay = Displays.main
        say("main display: \(mainDisplay)")

        let stage: Stage
        do {
            stage = try await Stage.make()
        } catch {
            fail("\(error)")
            return 1
        }
        say("virtual display: \(stage.summary)")

        say(await activate())

        if let live = options.live {
            return await openLive(live, options: options, on: stage)
        }
        if let focus = options.focus {
            return await renderFocus(into: focus, on: stage)
        }
        guard let output = options.output else { return 2 }
        return await renderAll(into: output, on: stage, mainDisplay: mainDisplay)
    }

    /// Brings RenderScreens forward as the window controller does, and where the system
    /// keeps another app in front, as on a CI runner, with the older call that insists, as
    /// the tests' key helper does. Says how it went.
    static func activate() async -> String {
        CCScreenRenderer.nested { CCWindowController.bringForward(application) }
        await CCScreenRenderer.settle(for: .milliseconds(300))
        if application.isActive { return "active: true, after activate()" }
        CCScreenRenderer.nested { application.activate(ignoringOtherApps: true) }
        await CCScreenRenderer.settle(for: .milliseconds(500))
        if application.isActive { return "active: true, after activate(ignoringOtherApps:)" }
        return "active: false: the system kept another app in front"
    }

    /// Draws every picture of the catalog into `folder`, then checks every file it should
    /// have written.
    static func renderAll(into folder: URL, on stage: Stage, mainDisplay: String) async -> Int32 {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RenderScreens-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        } catch {
            fail("cannot make \(folder.path) and \(scratch.path): \(error)")
            return 1
        }
        defer { try? FileManager.default.removeItem(at: scratch) }
        let clock = ContinuousClock()
        let start = clock.now
        var problems: [String] = []
        var files: [IndexFile] = []
        var bands: [String: CGFloat] = [:]
        // A picture of a screen that shows focus, taken while another app was in front, is set
        // aside and taken again once every other picture is drawn (CC-84).
        var takeAgain: [CCPictureSpec] = []
        for spec in CCCatalog.pictures {
            guard let entry = CCCatalog.entry(spec.screen), let state = entry.state(named: spec.state) else {
                problems.append("\(spec.file): not in the catalog")
                continue
            }
            do {
                let taken = try await take(spec, entry: entry, state: state, on: stage, scratch: scratch)
                try taken.picture.write(to: folder.appendingPathComponent(spec.file))
                let again = entry.showsFocus && !(taken.active && taken.key)
                if again {
                    takeAgain.append(spec)
                } else {
                    problems += taken.problems
                }
                bands[spec.file] = taken.band
                files.append(indexFile(spec, taken))
                var line = "drew \(spec.file): \(taken.picture.pixelWidth)x\(taken.picture.pixelHeight) px at "
                line += "\(taken.backingScale)x, band \(taken.band) pt, active: \(taken.active), key: \(taken.key), "
                line += "margin \(taken.margin.map { "\($0)" } ?? "unread")"
                if !taken.problems.isEmpty { line += "; \(taken.problems.count) problem(s)" }
                if again { line += "; another app was in front: it is taken again once every other picture is drawn" }
                say(line)
            } catch {
                problems.append("\(spec.file): \(error)")
            }
        }
        say("drew \(files.count) pictures in \(clock.now - start)")

        // A moment's other app does not fail the run: each picture set aside is taken again,
        // once RenderScreens has brought itself forward, and the second picture is the one kept,
        // with its line of index.json and its problems. One still taken while another app was in
        // front fails the run, as the first would have.
        if !takeAgain.isEmpty {
            say("taking \(takeAgain.count) picture(s) again, which another app was in front of as they were taken")
            CCScreenRenderer.nested { application.activate(ignoringOtherApps: true) }
            await CCScreenRenderer.settle(for: .milliseconds(1000))
        }
        for spec in takeAgain {
            guard let entry = CCCatalog.entry(spec.screen), let state = entry.state(named: spec.state) else { continue }
            do {
                let taken = try await take(spec, entry: entry, state: state, on: stage, scratch: scratch)
                try taken.picture.write(to: folder.appendingPathComponent(spec.file))
                problems += taken.problems.map { "\($0) (the second try, once every other picture was drawn)" }
                bands[spec.file] = taken.band
                if let at = files.firstIndex(where: { $0.file == spec.file }) {
                    files[at] = indexFile(spec, taken)
                }
                var line = "took \(spec.file) again: active: \(taken.active), key: \(taken.key)"
                if !taken.problems.isEmpty { line += "; \(taken.problems.count) problem(s)" }
                say(line)
            } catch {
                problems.append("\(spec.file): \(error) (the second try, once every other picture was drawn)")
            }
        }

        // Every entry, state, theme and size has its file, a 2x sRGB PNG of its window, the
        // screen's size under the band, that is not one flat colour.
        for spec in CCCatalog.pictures {
            let band = bands[spec.file] ?? 0
            if let problem = CCPictureCheck.problem(with: spec, band: band, in: folder),
                !problems.contains(where: { $0.hasPrefix(spec.file) })
            {
                problems.append(problem)
            }
        }

        let index = PictureIndex(
            renderer: "the live window, on a virtual display at 2x: \(LiveCapture.source)", scale: CCPicture.scale,
            colorSpace: "sRGB", macOS: macOSVersion, mainDisplay: mainDisplay, display: stage.summary, files: files)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(index).write(to: folder.appendingPathComponent("index.json"), options: .atomic)
        } catch {
            problems.append("index.json: \(error)")
        }

        guard problems.isEmpty else {
            for problem in problems {
                fail(problem)
            }
            fail("\(problems.count) problems in \(CCCatalog.pictures.count) pictures")
            return 1
        }
        say(
            "checked \(CCCatalog.pictures.count) pictures: every one is there, a live capture of the whole window at 2x in "
                + "sRGB, not one flat colour, with its ground in its margin and in the band at its top but for the window's "
                + "buttons, which sit inside the band, and every one that shows focus taken in the active app's key window")
        return 0
    }

    /// The line of index.json that says what a picture is, and how it was taken.
    static func indexFile(_ spec: CCPictureSpec, _ taken: Taken) -> IndexFile {
        IndexFile(
            file: spec.file, screen: spec.screen, state: spec.state, theme: spec.theme.rawValue,
            size: spec.size,
            points: .init(width: Int(spec.points.width), height: Int(spec.points.height)),
            window: .init(width: Int(taken.picture.points.width), height: Int(taken.picture.points.height)),
            band: Double(taken.band),
            pixels: .init(width: taken.picture.pixelWidth, height: taken.picture.pixelHeight),
            source: taken.source, backingScale: taken.backingScale, active: taken.active, key: taken.key,
            margin: taken.margin.map { "\($0)" } ?? "unread")
    }

    /// A picture as RenderScreens took it, and what index.json says of it.
    struct Taken {
        let picture: CCPicture
        /// The band at the top of the picture's window, in points: none in a picture drawn
        /// with cacheDisplay, which draws the screen below it only.
        let band: CGFloat
        let source: String
        let backingScale: Double
        let active: Bool
        let key: Bool
        let margin: CCRGBA?
        let problems: [String]
    }

    /// Opens a state's window on the stage, lets it settle and takes its picture from the
    /// live window. Where the capture fails, it draws the window with cacheDisplay instead,
    /// so that the file is there to look at, and says why, which fails the run.
    static func take(
        _ spec: CCPictureSpec, entry: CCCatalogEntry, state: CCCatalogState, on stage: Stage, scratch: URL
    ) async throws -> Taken {
        // As the app opens a window: no focus outline until a key moves focus (CC-76).
        CCFocusVisibility.shared.windowOpened()
        let window = CCScreenRenderer.window(
            entry.screen, theme: spec.theme, size: spec.points, on: stage.screen, content: state.view())
        defer { CCScreenRenderer.nested { window.close() } }
        await CCScreenRenderer.settle(for: .milliseconds(600))
        if !(application.isActive && window.isKeyWindow) {
            CCScreenRenderer.nested {
                application.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
            await CCScreenRenderer.settle(for: .milliseconds(400))
        }
        let active = application.isActive
        let key = window.isKeyWindow
        let backingScale = Double(window.backingScaleFactor)
        var problems: [String] = []
        if entry.showsFocus && !(active && key) {
            problems.append(
                "\(spec.file): taken while RenderScreens was the active app: \(active), with the window key: \(key). "
                    + "\(entry.screen.id) shows focus, which an app draws as a person sees it only in its key window while it is active")
        }

        let picture: CCPicture
        let source: String
        var band = CCScreenWindow.band(of: window)
        var isLive = true
        do {
            picture = try await LiveCapture.take(window, size: spec.points, theme: spec.theme, scratch: scratch)
            source = LiveCapture.source
        } catch {
            problems.append("\(spec.file): \(error)")
            picture = try CCScreenRenderer.draw(window, size: spec.points)
            source = "cacheDisplay, because the live capture failed: \(error)"
            band = 0
            isLive = false
        }
        let pixels = CCPixels(picture.image)
        if isLive, let pixels {
            problems += Band.problems(in: pixels, of: window, theme: spec.theme, ground: entry.ground)
                .map { "\(spec.file): \($0)" }
        }

        // The page's margin, halfway into it from the left and halfway down, is the screen's
        // ground, the canvas or a sheet's bg-solid: a picture whose colours did not come
        // through as they are shows another colour there. In the Studio's window, whose
        // sidebar's foot rises past halfway down 16 points in, it is the canvas right of the
        // panel (CC-70): the entry says which (CCCatalogMargin). Where the screen draws across
        // its margin, as the find panel's card's shadow does, the band alone shows the ground.
        let margin = pixels.map {
            $0.color(x: entry.margin.column(inWidth: $0.width, scale: CCPicture.scale), y: $0.height / 2)
        }
        let ground = entry.ground.value[spec.theme]
        if let margin, entry.marginShowsGround, !within(3, margin, ground) {
            problems.append("\(spec.file): the page's margin is \(margin), not the \(entry.ground.rawValue) \(ground)")
        } else if margin == nil {
            problems.append("\(spec.file): its pixels cannot be read")
        }
        return Taken(
            picture: picture, band: band, source: source, backingScale: backingScale, active: active, key: key,
            margin: margin, problems: problems)
    }

    /// Opens a state in its window at the screen's minimum size, as the pictures draw it,
    /// says the window's number and the picture it matches, and keeps it open. With a
    /// folder for it, it first draws the window with cacheDisplay there.
    static func openLive(_ id: String, options: Options, on stage: Stage) async -> Int32 {
        guard let entry = CCCatalog.entry(id) else {
            fail("no screen \(id) in the catalog: \(CCCatalog.entries.map(\.screen.id).joined(separator: ", "))")
            return 2
        }
        let state = options.state.flatMap(entry.state(named:)) ?? (options.state == nil ? entry.states.first : nil)
        guard let state else {
            fail("\(id) has no state \(options.state ?? ""): \(entry.states.map(\.name).joined(separator: ", "))")
            return 2
        }
        let size = entry.screen.minimumSize
        CCFocusVisibility.shared.windowOpened()
        let window = CCScreenRenderer.window(
            entry.screen, theme: options.theme, size: size, on: stage.screen, content: state.view())
        await CCScreenRenderer.settle(for: .seconds(1))
        if !(application.isActive && window.isKeyWindow) {
            CCScreenRenderer.nested {
                application.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
            await CCScreenRenderer.settle(for: .milliseconds(400))
        }
        let spec = CCPictureSpec(
            screen: id, state: state.name, theme: options.theme, size: CCPictureSpec.minimum, points: size)
        // Not "window ...": compare.sh reads the first line that starts so as the window's number.
        say("live: \(window.backingScaleFactor)x, active: \(application.isActive), key: \(window.isKeyWindow)")
        if let folder = options.cacheDisplay {
            let file = spec.file.replacingOccurrences(of: ".png", with: "-cachedisplay.png")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try CCScreenRenderer.draw(window, size: size).write(to: folder.appendingPathComponent(file))
                say("cachedisplay \(file)")
            } catch {
                fail("cacheDisplay could not draw \(file): \(error)")
            }
        }
        say("window \(window.windowNumber) \(spec.file)")
        try? await Task.sleep(for: .seconds(options.seconds))
        CCScreenRenderer.nested { window.close() }
        return 0
    }

    /// A walk of the keyboard's focus through one state of a screen.
    struct FocusWalk {
        let screen: String
        let state: String
        /// As many Tabs as this, or, with none, round the window's controls once: until focus
        /// is back on the control it was on as the window opened, or, with none then, on the
        /// first the first Tab reached. That control is back where it was in the window, or
        /// where it was in the content of the scroll view it lies in, however far that scrolled.
        var tabs: Int?
        /// The Tabs its round takes, counted from its fixture: the most it may take before it
        /// fails for not coming back to its first stop. With none, ``RenderScreens/roundLimit``.
        var round: Int?
    }

    /// The walks CI draws: every kind of control that takes focus, on every ground the focus
    /// outline is drawn on.
    static let focusWalks: [FocusWalk] = [
        // Every stop of a board's room, from the first board in the sidebar round to it again.
        FocusWalk(screen: CCStudioPage.screen.id, state: "counts"),
        // To the button on the room's warning line, Retry: the two boards, This Mac's Pair a
        // board… and Notifications…, the four worlds (CC-55, CC-56, CC-63), New task in the
        // console, then Retry. Three fewer since the appearances went to Settings (CC-77).
        FocusWalk(screen: CCStudioPage.screen.id, state: "cannot-be-reached", tabs: 9),
        // The empty room's Pair a board….
        FocusWalk(screen: CCStudioPage.screen.id, state: "no-board-paired"),
        // The board's field and Ask for a code.
        FocusWalk(screen: CCPairingPage.screen.id, state: "no-code"),
        // A primary button and two outlined ones.
        FocusWalk(screen: CCPairingPage.screen.id, state: "answer-lost"),
        // The danger button, and Cancel.
        FocusWalk(screen: CCPairingPage.screen.id, state: "unpair"),
        // Continue.
        FocusWalk(screen: CCOnboardingPage.screen.id, state: "welcome"),
        // The pairing view's buttons on the pair step, and Back.
        FocusWalk(screen: CCOnboardingPage.screen.id, state: "pair-code"),
        // CC-68: the tools' three Choose… on their card, claude's, codex's (CC-65) and cycle's,
        // then Back and Continue. The card scrolls cycle's into sight, so the round comes back
        // to claude's higher in the window, where the card's content still holds it (CC-79).
        FocusWalk(screen: CCOnboardingPage.screen.id, state: "tools-not-found"),
        // CC-68: the four world cards, the three appearance cards, Back and Open CC.
        FocusWalk(screen: CCOnboardingPage.screen.id, state: "world-rooms"),
        // A task's page from its title, where focus lands as it opens: the sidebar, Back,
        // and the link to its plan (CC-21); no console button since CC-40.
        FocusWalk(screen: CCStudioPages.screen(.task).id, state: "content"),
        // The access requests: each row that opens its task, and Approve and Deny beside
        // each request that waits on a decision (CC-29; no console button since CC-37).
        FocusWalk(screen: CCStudioPages.screen(.requests).id, state: "content"),
        // A plan, forty stops (CC-70): the sidebar's eight, Back, the title, where focus
        // lands as it opens, and the plan's four steps, Change the plan…, Close…, Propose a
        // change… and Link a task…; then its parts' rows, each opening its task, with the steps
        // beside them: the task it holds, with Keep as unplanned, Move… and Take out of the plan;
        // the two proposals, each with Accept as is and Reject…; the reader phase's two tasks and
        // Check… on its two exit criteria; the studio phase's three tasks, one with Already
        // satisfies it, and its three exit criteria's Check… and Uncheck…; the unplanned task,
        // with Move… and Take out of the plan; and the two changes. Forty-three, past roundLimit,
        // since the switcher gained its four worlds (CC-55, CC-56, CC-63), and three fewer since
        // the appearances went to Settings (CC-77): at roundLimit now, its round still named.
        FocusWalk(screen: CCStudioPages.screen(.plan).id, state: "content", round: 40),
        // The Notifications window (CC-7): Open System Settings on the canvas, then each
        // board's switches on its card.
        FocusWalk(screen: CCNotificationsPage.screen.id, state: "permission-denied"),
        // CC-55: the Office round, nineteen stops: the sidebar's seven, then the room's sign, each
        // desk and its bubble, the tray's two papers, and the four papers of the person's office.
        FocusWalk(screen: CCStudioOffice.screen.id, state: "one-board"),
        // Orbit (CC-56), fifteen stops: the sidebar's seven, then the board's body and its seven
        // items, each on its ring, round to the first board again.
        FocusWalk(screen: CCStudioOrbit.screen.id, state: "one-board"),
        // The Terminal (CC-63), twenty stops: the sidebar's seven, then its lines, the four
        // things waiting, the table's three sessions and the five latest events, and the cc>
        // line, round to the first board again.
        FocusWalk(screen: CCStudioTerminal.screen.id, state: "one-board"),
        // CC-61: a session's terminal, closed with the session running on in herdr-core: its
        // one stop, Open the terminal, round to itself.
        FocusWalk(screen: CCSessionTerminalPages.screen.id, state: "terminal-detached"),
        // CC-77: Settings' General tab, eight stops: the four tabs, the three appearances' cards
        // and Show the Island's switch, round to the first tab again. Under roundLimit, as the
        // Tools tab's round is, so neither names its round.
        FocusWalk(screen: CCSettingsPage.screen.id, state: "general"),
        // CC-77: Settings' Tools tab, seven stops: the four tabs, then claude's, codex's and
        // cycle's Choose… on their card, round to the first tab again.
        FocusWalk(screen: CCSettingsPage.screen.id, state: "tools-not-found"),
    ]

    /// The most Tabs a round may take before it fails for not coming back to its first stop,
    /// for a walk that does not count its round.
    static let roundLimit = 40

    /// Draws each walk of ``focusWalks``, light and dark, into `folder`.
    static func renderFocus(into folder: URL, on stage: Stage) async -> Int32 {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RenderScreens-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        } catch {
            fail("cannot make \(folder.path) and \(scratch.path): \(error)")
            return 1
        }
        defer { try? FileManager.default.removeItem(at: scratch) }
        say("keyboard navigation: AppleKeyboardUIMode \(UserDefaults.standard.integer(forKey: "AppleKeyboardUIMode"))")
        var problems: [String] = []
        var drawn = 0
        for walk in focusWalks {
            guard let entry = CCCatalog.entry(walk.screen), let state = entry.state(named: walk.state) else {
                problems.append("\(walk.screen) has no state \(walk.state) in the catalog")
                continue
            }
            for theme in CCTheme.allCases {
                let taken = await renderFocus(walk, entry: entry, state: state, theme: theme, into: folder, on: stage, scratch: scratch)
                problems += taken.problems
                drawn += taken.pictures
            }
        }
        guard problems.isEmpty else {
            for problem in problems {
                fail(problem)
            }
            return 1
        }
        say("drew \(drawn) focus pictures of \(focusWalks.count) walks, light and dark: each Tab moved focus, and each round came back to its first stop")
        return 0
    }

    /// Walks the focus through one state in one theme, taking the window at each stop.
    static func renderFocus(
        _ walk: FocusWalk, entry: CCCatalogEntry, state: CCCatalogState, theme: CCTheme, into folder: URL, on stage: Stage,
        scratch: URL
    ) async -> (pictures: Int, problems: [String]) {
        let name = "\(walk.screen)-\(walk.state)-\(theme.rawValue)"
        let size = entry.screen.minimumSize
        // The keyboard's walk: the outline round every stop, the window's first included (CC-76).
        CCFocusVisibility.shared.keyboardWalk()
        let window = CCScreenRenderer.window(entry.screen, theme: theme, size: size, on: stage.screen, content: state.view())
        defer { CCScreenRenderer.nested { window.close() } }
        await CCScreenRenderer.settle(for: .milliseconds(600))
        if !(application.isActive && window.isKeyWindow) {
            CCScreenRenderer.nested {
                application.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
            await CCScreenRenderer.settle(for: .milliseconds(400))
        }
        guard application.isActive && window.isKeyWindow else {
            return (0, ["\(name): the window was not key in the active app, so it draws no focus"])
        }
        var problems: [String] = []
        var pictures = 0
        /// Takes the window after `tabs` Tabs: nil, or what went wrong.
        func take(_ tabs: Int, focus: CGRect?) async -> String? {
            let file = "\(name)-focus-\(tabs).png"
            do {
                let picture = try await LiveCapture.take(window, size: size, theme: theme, scratch: scratch)
                try picture.write(to: folder.appendingPathComponent(file))
                let sight = focus.flatMap { scrollSight(in: window, around: $0) }
                say(
                    "drew \(file): focus at \(describe(focus))\(sight.map { ", in a scroll view showing \(describe($0))" } ?? ""), "
                        + "from the window's top left, on \(responderKind(in: window))")
                if let focus, let problem = outlineCut(focus, by: sight) {
                    return "\(file): \(problem)"
                }
                return nil
            } catch {
                return "\(file): \(error)"
            }
        }
        /// A stop the window shows whole: its outline is drawn where the picture can show it.
        func inSight(_ focus: CGRect?, _ tabs: Int) -> String? {
            guard let focus, let content = window.contentView, !content.bounds.contains(focus) else { return nil }
            return "\(name)-focus-\(tabs).png: focus at \(describe(focus)) lies outside the window, which shows \(describe(content.bounds))"
        }
        var first = focusFrame(in: window)
        // The first stop where its scroll view's content holds it, which a scroll does not move:
        // a round that scrolled the content brings it back higher in the window (CC-79).
        var firstPlace = first.map { place(of: $0, in: window) }
        let openedWithFocus = first != nil
        var before = (frame: first, responder: window.firstResponder.map { ObjectIdentifier($0) })
        if let problem = inSight(first, 0) { problems.append(problem) }
        if let problem = await take(0, focus: first) { problems.append(problem) } else { pictures += 1 }
        let round = walk.round ?? roundLimit
        var tabs = 0
        while true {
            if let limit = walk.tabs, tabs >= limit { break }
            guard tabs < round else {
                problems.append(
                    "\(name): \(round) Tabs did not bring focus back to its first stop, at \(describe(first)); "
                        + "focus is at \(describe(focusFrame(in: window))) on \(responderKind(in: window)), "
                        + "with RenderScreens active: \(application.isActive) and the window key: \(window.isKeyWindow)")
                break
            }
            await pressTab(in: window)
            tabs += 1
            let focus = focusFrame(in: window)
            let responder = window.firstResponder.map { ObjectIdentifier($0) }
            guard let shown = focus else {
                problems.append("\(name)-focus-\(tabs).png: Tab left nothing with focus")
                break
            }
            if first == nil {
                first = shown
                firstPlace = place(of: shown, in: window)
            } else if walk.tabs == nil, shown == first || (firstPlace.map { place(of: shown, in: window).isSame(as: $0) } ?? false) {
                let moved = shown == first ? "" : ", at \(describe(shown)) in the window: its scroll view moved it from \(describe(first))"
                say("\(name): Tab \(tabs) brought focus back to its first stop\(moved), a round of \(openedWithFocus ? tabs : tabs - 1)")
                break
            }
            // The same responder in the same place: a scroll view that brought the next stop
            // into sight may show it where the last one was.
            if focus == before.frame, responder == before.responder {
                // Whether the app was still in front says whether the Tab reached it at all.
                problems.append(
                    "\(name)-focus-\(tabs).png: Tab left focus where it was, at \(describe(focus)) on \(responderKind(in: window)), "
                        + "with RenderScreens active: \(application.isActive) and the window key: \(window.isKeyWindow)")
            }
            before = (focus, responder)
            if let problem = inSight(focus, tabs) { problems.append(problem) }
            if let problem = await take(tabs, focus: focus) { problems.append(problem) } else { pictures += 1 }
        }
        return (pictures, problems)
    }

    /// Presses Tab in a window as a person does: the key down and up go on this app's queue,
    /// come off it, and go through `sendEvent`, as the tests' key helper presses keys.
    static func pressTab(in window: NSWindow) async {
        await keepForward(window)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard
                let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t",
                    isARepeat: false, keyCode: 48)
            else { continue }
            application.postEvent(event, atStart: true)
            let mask: NSEvent.EventTypeMask = type == .keyDown ? .keyDown : .keyUp
            if let taken = application.nextEvent(matching: mask, until: Date(timeIntervalSinceNow: 1), inMode: .default, dequeue: true) {
                CCScreenRenderer.nested { application.sendEvent(taken) }
            }
        }
        await CCScreenRenderer.settle(for: .milliseconds(400))
    }

    /// Brings RenderScreens and the walk's window forward again before a Tab, where the system
    /// put another app in front during the walk: a Tab of an app in the back goes to no window,
    /// and each one after it failed for leaving focus where it was (CC-79). The tests' key
    /// helper does the same before each key. Said in the log each time it was needed.
    static func keepForward(_ window: NSWindow) async {
        guard window.isVisible, !(application.isActive && window.isKeyWindow) else { return }
        say("before a Tab, RenderScreens active: \(application.isActive) and the window key: \(window.isKeyWindow); bringing them forward")
        CCScreenRenderer.nested {
            application.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
        await CCScreenRenderer.settle(for: .milliseconds(400))
    }

    /// Where the control that has focus lies, from the window's top left: the first
    /// responder's alignment rect, a proxy view of SwiftUI's over the control it stands for,
    /// or, in a field being typed in, the field round the field editor that has focus.
    ///
    /// The alignment rect is where SwiftUI lays the control out, and so where `ccFocusRing`
    /// draws the outline round it. An AppKit control's frame runs past it by the control's
    /// alignment insets, room for the system's own ring: the system's switch, which the
    /// Notifications window drew until CC-45, had a frame two points wider than the card left
    /// it, and its outline was measured cut where it lay whole (CC-44). A view with no such
    /// insets has its frame.
    static func focusFrame(in window: NSWindow) -> CGRect? {
        guard var view = window.firstResponder as? NSView, view !== window.contentView, let content = window.contentView else {
            return nil
        }
        if let editor = view as? NSText, let field = editor.delegate as? NSTextField { view = field }
        let aligned = view.alignmentRect(forFrame: view.frame)
        let frame = view.superview.map { $0.convert(aligned, to: nil) } ?? view.convert(view.bounds, to: nil)
        return CGRect(x: frame.minX, y: content.bounds.height - frame.maxY, width: frame.width, height: frame.height)
    }

    /// What the first responder is, for the log of a walk: its class, and its alignment
    /// insets where it has any.
    static func responderKind(in window: NSWindow) -> String {
        guard let responder = window.firstResponder else { return "no responder" }
        let kind = String(describing: type(of: responder))
        guard let view = responder as? NSView else { return kind }
        let insets = view.alignmentRectInsets
        guard insets.top != 0 || insets.left != 0 || insets.bottom != 0 || insets.right != 0 else { return kind }
        return "\(kind), alignment insets \(insets.top) \(insets.left) \(insets.bottom) \(insets.right)"
    }

    /// Where the scroll view round the control that has focus shows its content, from the
    /// window's top left: the clip view of the AppKit scroll view a SwiftUI one stands on,
    /// the responder's own or else the one it lies over. Nil when it lies in none.
    static func scrollSight(in window: NSWindow, around focus: CGRect) -> CGRect? {
        guard let content = window.contentView, let scroller = enclosingScrollView(in: window, around: focus) else { return nil }
        return sight(of: scroller, in: content)
    }

    /// The AppKit scroll view a SwiftUI one stands on, round the control that has focus: the
    /// responder's own, or else the one whose clip view it lies over. Nil when it lies in none.
    static func enclosingScrollView(in window: NSWindow, around focus: CGRect) -> NSScrollView? {
        if let view = window.firstResponder as? NSView, let scrollView = view.enclosingScrollView {
            return scrollView
        }
        guard let content = window.contentView else { return nil }
        var found: NSScrollView?
        func search(_ view: NSView) {
            for child in view.subviews where found == nil {
                if let scrollView = child as? NSScrollView,
                    sight(of: scrollView, in: content).contains(CGPoint(x: focus.midX, y: focus.midY))
                {
                    found = scrollView
                } else {
                    search(child)
                }
            }
        }
        search(content)
        return found
    }

    /// Where a scroll view shows its content, its clip view, from the window's top left.
    static func sight(of scrollView: NSScrollView, in content: NSView) -> CGRect {
        let clip = scrollView.contentView
        let frame = clip.convert(clip.bounds, to: nil)
        return CGRect(x: frame.minX, y: content.bounds.height - frame.maxY, width: frame.width, height: frame.height)
    }

    /// Where a stop lies as a round tells it again: in the content of the scroll view it lies
    /// in, or in the window where it lies in none. A scroll moves the control in the window and
    /// the content with it, so its place in the content stays where it was (CC-79).
    struct StopPlace {
        /// The scroll view it lies in, or nil for the window.
        let scrollView: ObjectIdentifier?
        /// Its frame in that scroll view's document view, or in the window from its top left.
        let frame: CGRect

        /// The same place: in the same scroll view, or in none, and the same frame to a pixel,
        /// for frames that land between two.
        func isSame(as other: StopPlace) -> Bool {
            guard scrollView == other.scrollView else { return false }
            let slack = 1 / CGFloat(CCPicture.scale)
            return abs(frame.minX - other.frame.minX) <= slack && abs(frame.minY - other.frame.minY) <= slack
                && abs(frame.width - other.frame.width) <= slack && abs(frame.height - other.frame.height) <= slack
        }
    }

    /// The place of the stop at `focus`, a frame from the window's top left as ``focusFrame(in:)``
    /// gives it.
    static func place(of focus: CGRect, in window: NSWindow) -> StopPlace {
        guard let content = window.contentView, let scroller = enclosingScrollView(in: window, around: focus),
            let document = scroller.documentView
        else { return StopPlace(scrollView: nil, frame: focus) }
        // Back to the window's own coordinates, from its bottom left, as focusFrame had it.
        let inWindow = CGRect(x: focus.minX, y: content.bounds.height - focus.maxY, width: focus.width, height: focus.height)
        return StopPlace(scrollView: ObjectIdentifier(scroller), frame: document.convert(inWindow, from: nil))
    }

    /// The focus outline cut by the scroll view the control lies in: its top or its bottom,
    /// `reach` beyond the control's, outside what the scroll view shows. Nil when whole, or
    /// when the control lies in no scroll view. Across, the responder's frame can run under
    /// a scroll bar, so only up and down are measured, where a scroll view cuts.
    static func outlineCut(_ focus: CGRect, by sight: CGRect?) -> String? {
        guard let sight else { return nil }
        // A pixel either way, for frames that land between two.
        let slack = 1 / CGFloat(CCPicture.scale)
        let top = focus.minY - CCFocusRing.reach, bottom = focus.maxY + CCFocusRing.reach
        guard top < sight.minY - slack || bottom > sight.maxY + slack else { return nil }
        return "the outline round \(describe(focus)) runs from \(Int(top)) to \(Int(bottom)) pt, and its scroll view shows \(Int(sight.minY)) to \(Int(sight.maxY)): the outline is cut"
    }

    static func describe(_ frame: CGRect?) -> String {
        frame.map { "(\(Int($0.minX)), \(Int($0.minY))) \(Int($0.width))x\(Int($0.height))" } ?? "nothing"
    }

    static var macOSVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    /// Whether two colours are within `steps` of each other, channel by channel.
    static func within(_ steps: Int, _ a: CCRGBA, _ b: CCRGBA) -> Bool {
        abs(Int(a.red) - Int(b.red)) <= steps && abs(Int(a.green) - Int(b.green)) <= steps
            && abs(Int(a.blue) - Int(b.blue)) <= steps
    }
}

/// RenderScreens' own display: virtual, at two pixels a point, with room for the widest
/// picture's window, band and all, below the display's menu bar.
@MainActor
struct Stage {
    /// 1920x1200 points: 3840x2400 pixels.
    static let width = 1920
    static let height = 1200

    let display: RSVirtualDisplay
    let screen: NSScreen
    let modes: String

    /// The display's id, size and scale, and its modes, for the log and index.json.
    var summary: String {
        "\(display.displayID), \(Displays.describe(screen)); \(modes)"
    }

    /// How long macOS has to add the display, to offer its modes, and to give AppKit its screen.
    static let patience: Duration = .seconds(20)

    /// Makes the display, waits until macOS offers its 2x mode, sets it, and waits until
    /// AppKit has it as a screen at 2x. Says each step in the log, and fails, saying why,
    /// where macOS refuses any of it.
    static func make() async throws -> Stage {
        Displays.logChanges()
        let display: RSVirtualDisplay
        do {
            display = try RSVirtualDisplay(name: "RenderScreens", width: UInt32(width), height: UInt32(height))
        } catch {
            throw CCPictureError("no virtual display: \(error.localizedDescription)")
        }
        let id = display.displayID
        let clock = ContinuousClock()
        let start = clock.now
        say("virtual display \(id): made; \(Displays.state(of: id)); \(Displays.modes(of: id))")

        // macOS adds the display, and then its modes, a moment after it is made: the run
        // loop runs meanwhile, which hands macOS's news of it on.
        func isStageMode(_ mode: CGDisplayMode) -> Bool {
            mode.width == width && mode.height == height && mode.pixelWidth == width * 2 && mode.pixelHeight == height * 2
        }
        var modes = Displays.modes(of: id)
        var saidModes = !modes.all.isEmpty
        while !modes.all.contains(where: isStageMode), clock.now < start.advanced(by: patience) {
            await CCScreenRenderer.settle(for: .milliseconds(100))
            modes = Displays.modes(of: id)
            if !saidModes, !modes.all.isEmpty {
                saidModes = true
                say("virtual display \(id): offers modes after \(clock.now - start); \(Displays.state(of: id)); \(modes)")
            }
        }
        guard let mode = modes.all.first(where: { isStageMode($0) && $0.isUsableForDesktopGUI() }) ?? modes.all.first(where: isStageMode)
        else {
            throw CCPictureError(
                "after \(clock.now - start), the virtual display \(id) offers no mode of \(width)x\(height) pt at 2x: "
                    + "\(Displays.state(of: id)); \(modes); online displays: \(Displays.online)")
        }
        let isCurrent = modes.current.map(isStageMode) ?? false
        if !isCurrent {
            // For this process's life: with CGDisplaySetDisplayMode, and where macOS refuses
            // that, in a configuration of the displays, as Chromium's tests set the modes of
            // their virtual displays.
            let result = CGDisplaySetDisplayMode(id, mode, nil)
            if result != .success {
                say("virtual display \(id): CGDisplaySetDisplayMode refused \(Displays.describe(mode)): CGError \(result.rawValue)")
                var configuration: CGDisplayConfigRef?
                var configured = CGBeginDisplayConfiguration(&configuration)
                if configured == .success {
                    configured = CGConfigureDisplayWithDisplayMode(configuration, id, mode, nil)
                    if configured == .success {
                        configured = CGCompleteDisplayConfiguration(configuration, .forAppOnly)
                    } else {
                        _ = CGCancelDisplayConfiguration(configuration)
                    }
                }
                guard configured == .success else {
                    throw CCPictureError(
                        "macOS refused the virtual display \(id) the mode \(Displays.describe(mode)): CGError \(result.rawValue), "
                            + "and in a configuration of the displays, CGError \(configured.rawValue); \(Displays.state(of: id)); \(modes)")
                }
            }
        }
        say("virtual display \(id): in \(Displays.describe(mode)) after \(clock.now - start)")

        // AppKit learns of the display and of its mode through the run loop.
        let end = clock.now.advanced(by: patience)
        while clock.now < end {
            if let screen = NSScreen.screens.first(where: { $0.cgDisplayID == id }),
                screen.backingScaleFactor == CGFloat(CCPicture.scale),
                Int(screen.frame.width) == width, Int(screen.frame.height) == height
            {
                say("virtual display \(id): AppKit's screen after \(clock.now - start), \(Displays.describe(screen))")
                return Stage(display: display, screen: screen, modes: "\(Displays.modes(of: id))")
            }
            await CCScreenRenderer.settle(for: .milliseconds(100))
        }
        let screens = NSScreen.screens.map { "\($0.cgDisplayID.map { "\($0)" } ?? "?"): \(Displays.describe($0))" }
        throw CCPictureError(
            "after \(clock.now - start), AppKit has no screen of the virtual display \(id) at \(width)x\(height) pt and 2x: "
                + "its screens are \(screens.joined(separator: "; ")); \(Displays.state(of: id)); \(Displays.modes(of: id))")
    }
}

/// What the log says of displays and their modes.
enum Displays {
    /// The modes a display offers, HiDPI ones included, and the one it is in.
    struct Modes: CustomStringConvertible {
        let all: [CGDisplayMode]
        let current: CGDisplayMode?

        var description: String {
            "mode \(current.map { Displays.describe($0) } ?? "none") of \(all.count): "
                + all.map { Displays.describe($0) }.joined(separator: ", ")
        }
    }

    static func modes(of id: CGDirectDisplayID) -> Modes {
        let options = [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary
        let all = (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode]) ?? []
        return Modes(all: all, current: CGDisplayCopyDisplayMode(id))
    }

    static func describe(_ mode: CGDisplayMode) -> String {
        "\(mode.width)x\(mode.height) pt (\(mode.pixelWidth)x\(mode.pixelHeight) px)"
    }

    /// Whether CoreGraphics has the display online and drawing, and where and how big.
    static func state(of id: CGDirectDisplayID) -> String {
        let bounds = CGDisplayBounds(id)
        return "online: \(CGDisplayIsOnline(id) != 0), active: \(CGDisplayIsActive(id) != 0), "
            + "at \(Int(bounds.minX)),\(Int(bounds.minY)) \(Int(bounds.width))x\(Int(bounds.height)) pt, "
            + "\(CGDisplayPixelsWide(id))x\(CGDisplayPixelsHigh(id)) px"
    }

    /// The displays CoreGraphics has online.
    static var online: String {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success else { return "unknown" }
        let room = count
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(room))
        guard CGGetOnlineDisplayList(room, &ids, &count) == .success else { return "unknown" }
        return ids.prefix(Int(count)).map { "\($0)" }.joined(separator: ", ")
    }

    /// Says in the log each change macOS makes to its displays, from now on.
    static func logChanges() {
        CGDisplayRegisterReconfigurationCallback(
            { id, flags, _ in
                let names: [(flag: CGDisplayChangeSummaryFlags, name: String)] = [
                    (.beginConfigurationFlag, "begins"), (.addFlag, "added"), (.removeFlag, "removed"),
                    (.enabledFlag, "enabled"), (.disabledFlag, "disabled"), (.setModeFlag, "mode set"),
                    (.movedFlag, "moved"), (.setMainFlag, "made main"), (.mirrorFlag, "mirrored"),
                    (.unMirrorFlag, "unmirrored"), (.desktopShapeChangedFlag, "desktop reshaped"),
                ]
                let said = names.filter { flags.contains($0.flag) }.map { $0.name }
                let line = "display \(id) changes: \(said.isEmpty ? "flags \(flags.rawValue)" : said.joined(separator: ", "))"
                FileHandle.standardOutput.write(Data((line + "\n").utf8))
            }, nil)
    }

    @MainActor static func describe(_ screen: NSScreen) -> String {
        "\(Int(screen.frame.width))x\(Int(screen.frame.height)) pt at \(screen.backingScaleFactor)x"
    }

    /// The main display: its size and scale, and every mode it offers.
    @MainActor static var main: String {
        let id = CGMainDisplayID()
        let screen = NSScreen.screens.first { $0.cgDisplayID == id }
        return "\(id), \(screen.map { describe($0) } ?? "no screen"); \(modes(of: id))"
    }
}

extension NSScreen {
    /// The display the screen shows, as CoreGraphics names it.
    @MainActor var cgDisplayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

/// How RenderScreens takes its pictures: each window as it is on its display, captured with
/// screencapture -l, whole, in sRGB.
@MainActor
enum LiveCapture {
    static let source =
        "screencapture -l of the whole live window, the band at its top and the window's buttons in it included, "
        + "over the canvas colour where the window's corners are round"

    /// The whole window as it is on its display, the band at its top included: it must draw
    /// at ``CCPicture/scale``, and the screen below the band must be `size` points. Where the
    /// window's rounded corners leave the capture clear, the picture shows the theme's canvas,
    /// the window's own background.
    static func take(_ window: NSWindow, size: CGSize, theme: CCTheme, scratch: URL) async throws -> CCPicture {
        let scale = CGFloat(CCPicture.scale)
        guard window.backingScaleFactor == scale else {
            throw CCPictureError(
                "the window draws at \(window.backingScaleFactor)x, on \(window.screen?.localizedName ?? "no display"), not \(CCPicture.scale)x")
        }
        let screen = window.contentLayoutRect.size
        guard screen == size else {
            throw CCPictureError(
                "the screen below the window's band is \(screen.width)x\(screen.height) points, not \(size.width)x\(size.height)")
        }
        let file = scratch.appendingPathComponent("window-\(window.windowNumber).png")
        try? FileManager.default.removeItem(at: file)
        try await screencapture(window.windowNumber, to: file)
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
            let captured = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw CCPictureError("screencapture wrote nothing ImageIO can read") }

        // The capture is the whole window at its display's scale, band and all: the content
        // view fills the window, so there is nothing to cut off.
        let frame = window.frame
        let expected = (width: Int((frame.width * scale).rounded()), height: Int((frame.height * scale).rounded()))
        guard captured.width == expected.width, captured.height == expected.height else {
            throw CCPictureError(
                "the capture is \(captured.width)x\(captured.height) px, not the window's \(frame.width)x\(frame.height) points at \(CCPicture.scale)x")
        }

        // In sRGB, eight bits a channel: ColorSync converts from the display's colours.
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: captured.width, height: captured.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CCPictureError("CoreGraphics cannot make an sRGB bitmap of \(captured.width)x\(captured.height)") }
        let bounds = CGRect(x: 0, y: 0, width: captured.width, height: captured.height)
        context.setFillColor(NSColor.cc(CCColorToken.canvas.value[theme]).cgColor)
        context.fill(bounds)
        context.draw(captured, in: bounds)
        guard let image = context.makeImage() else { throw CCPictureError("the sRGB bitmap holds no image") }
        return CCPicture(image: image, points: frame.size)
    }

    /// Captures one window, without its shadow and without a sound, into `file`.
    static func screencapture(_ window: Int, to file: URL) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l", String(window), file.path]
        let said = Pipe()
        process.standardOutput = said
        process.standardError = said
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            process.terminationHandler = { _ in continuation.resume() }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
        let output = String(decoding: said.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: file.path) else {
            throw CCPictureError(
                "screencapture -l \(window) exited with \(process.terminationStatus)\(output.isEmpty ? " and wrote no file" : ": \(output)")")
        }
    }
}

/// What a picture must show of the band at the top of its window (CC-16): the screen's
/// ground up to the window's top edge, the canvas or a sheet's bg-solid, with no title bar
/// strip, and the window's three buttons inside it, with nothing else drawn there.
@MainActor
enum Band {
    /// How far round a window button a pixel is still the button's: its antialiased edge.
    static let buttonRoom = CCSpace.space1
    /// How far in from the window's sides, and down from its top, the band is read: the
    /// window's rounded corners and its edge leave the ground a level or more off there.
    static let side = CCSpace.space3
    static let top = CCSpace.space2

    /// What is wrong with the band in a picture of `window`: nothing when the window's three
    /// buttons lie inside it and show, and every other pixel of it is the screen's `ground`.
    static func problems(in pixels: CCPixels, of window: NSWindow, theme: CCTheme, ground token: CCColorToken) -> [String] {
        let band = CCScreenWindow.band(of: window)
        guard band > 0 else {
            return ["the window has no band at its top: its content's layout rect is \(window.contentLayoutRect) of \(window.frame)"]
        }
        let buttons = CCScreenWindow.buttonFrames(of: window)
        var problems: [String] = []
        if buttons.count != 3 { problems.append("the window shows \(buttons.count) of its three buttons") }
        for button in buttons where !(button.minX > 0 && button.minY > 0 && button.maxY <= band) {
            problems.append("a window button lies at \(RenderScreens.describe(button)), not inside the band, \(band) points tall")
        }
        let scale = CGFloat(CCPicture.scale)
        let ground = token.value[theme]
        func point(_ x: Int, _ y: Int) -> CGPoint {
            CGPoint(x: (CGFloat(x) + 0.5) / scale, y: (CGFloat(y) + 0.5) / scale)
        }
        // Every pixel of the band but the buttons' is the ground.
        let room = buttons.map { $0.insetBy(dx: -buttonRoom, dy: -buttonRoom) }
        let rows = Int(top * scale)..<max(Int(top * scale), min(pixels.height, Int(band * scale)))
        let columns = Int(side * scale)..<max(Int(side * scale), pixels.width - Int(side * scale))
        var off = 0
        var first: String?
        for y in rows {
            for x in columns {
                let here = point(x, y)
                if room.contains(where: { $0.contains(here) }) { continue }
                let color = pixels.color(x: x, y: y)
                guard !RenderScreens.within(3, color, ground) else { continue }
                off += 1
                if first == nil { first = "\(color) at (\(here.x), \(here.y)) pt" }
            }
        }
        if let first {
            problems.append("\(off) pixels of the band, \(band) points tall, are not the \(token.rawValue) \(ground): the first is \(first)")
        }
        // Each button shows in the picture: something other than the ground lies inside it.
        for button in buttons {
            let xs = max(0, Int(button.minX * scale))..<min(pixels.width, Int(button.maxX * scale))
            let ys = max(0, Int(button.minY * scale))..<min(pixels.height, Int(button.maxY * scale))
            let shows = ys.contains { y in xs.contains { x in !RenderScreens.within(3, pixels.color(x: x, y: y), ground) } }
            if !shows { problems.append("the window button at \(RenderScreens.describe(button)) does not show") }
        }
        return problems
    }
}

/// A line on standard output, written at once, so a script that reads it sees it now.
func say(_ line: String) {
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}

/// A line on standard error.
func fail(_ line: String) {
    FileHandle.standardError.write(Data(("RenderScreens: " + line + "\n").utf8))
}

// The tool runs from here, below every declaration it uses: code after exit(1) is never run.
let application = NSApplication.shared
// A tool, not an app: no Dock icon, no menu bar, and never the regular policy.
application.setActivationPolicy(.accessory)
let renderer = RenderScreensDelegate(arguments: Array(CommandLine.arguments.dropFirst()))
application.delegate = renderer
application.run()
// RenderScreens ends with exit(), with the status its pictures earn. AppKit's loop returns
// only when something stopped it first, which must not pass for a run that drew them.
fail("AppKit's run loop returned before RenderScreens had finished")
exit(1)
