import AppKit
import CCDesign
import CCForMacUI
import CCTokens
import Foundation

// RenderScreens draws every entry of the catalog, in each of its states, in light and in
// dark, at the screen's minimum size and at 1440x960 points, into 2x sRGB PNGs, and
// writes index.json beside them. It fails when the fonts do not resolve, and when a
// picture is missing or one flat colour. It never starts the core: it does not link
// CCCoreLink. It is a tool for CI and for the owner's Mac, never part of the app.
//
//   RenderScreens [--fonts <folder>] <output folder>
//   RenderScreens [--fonts <folder>] --live <screen> [--state <name>] [--theme light|dark] [--seconds <n>]
//
// The second form opens one state in its window at the screen's minimum size, as the
// pictures draw it, prints `window <window number> <picture file>`, and keeps the window
// open for a while (60 s unless --seconds says). tools/render/compare.sh captures that
// window with screencapture and puts the capture beside the picture.

let application = NSApplication.shared
// A tool, not an app: no Dock icon, no menu bar, and never the regular policy.
application.setActivationPolicy(.accessory)
let renderer = RenderScreensDelegate(arguments: Array(CommandLine.arguments.dropFirst()))
application.delegate = renderer
application.run()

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
}

/// What the command line asks for.
struct Options {
    static let usage = """
        usage: RenderScreens [--fonts <folder>] <output folder>
               RenderScreens [--fonts <folder>] --live <screen> [--state <name>] [--theme light|dark] [--seconds <n>]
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
            default:
                guard !argument.hasPrefix("--"), output == nil else { throw CCPictureError("unexpected \(argument)") }
                output = URL(fileURLWithPath: argument, isDirectory: true)
            }
        }
        guard (live == nil) != (output == nil) else { throw CCPictureError("give an output folder, or --live <screen>") }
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
    let points: Size
    let pixels: Size
}

/// index.json: what each picture is, and how all of them were drawn.
struct PictureIndex: Codable {
    let renderer: String
    let scale: Int
    let colorSpace: String
    let macOS: String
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

        // Active, so the window that is key shows its focus as a person sees it.
        CCWindowController.bringForward(application)
        await CCScreenRenderer.settle(for: .milliseconds(300))
        let screen = NSScreen.main.map { "\(Int($0.frame.width))x\(Int($0.frame.height)) pt at \($0.backingScaleFactor)x" }
        say("RenderScreens on macOS \(macOSVersion); main display \(screen ?? "none"); active: \(application.isActive)")
        say("fonts: registered \(fonts.resolved.map(\.postScriptName).joined(separator: ", ")) from \(options.fonts.path)")

        if let live = options.live {
            return await openLive(live, options: options)
        }
        guard let output = options.output else { return 2 }
        return await renderAll(into: output)
    }

    /// Draws every picture of the catalog into `folder`, then checks every file it should
    /// have written.
    static func renderAll(into folder: URL) async -> Int32 {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            fail("cannot make \(folder.path): \(error)")
            return 1
        }
        let clock = ContinuousClock()
        let start = clock.now
        var problems: [String] = []
        var files: [IndexFile] = []
        for spec in CCCatalog.pictures {
            guard let entry = CCCatalog.entry(spec.screen), let state = entry.state(named: spec.state) else {
                problems.append("\(spec.file): not in the catalog")
                continue
            }
            do {
                let picture = try await CCScreenRenderer.render(entry, state: state, theme: spec.theme, size: spec.points)
                try picture.write(to: folder.appendingPathComponent(spec.file))
                files.append(
                    IndexFile(
                        file: spec.file, screen: spec.screen, state: spec.state, theme: spec.theme.rawValue,
                        size: spec.size,
                        points: .init(width: Int(spec.points.width), height: Int(spec.points.height)),
                        pixels: .init(width: picture.pixelWidth, height: picture.pixelHeight)))
                say("drew \(spec.file): \(picture.pixelWidth)x\(picture.pixelHeight) px")
            } catch {
                problems.append("\(spec.file): \(error)")
            }
        }
        say("drew \(files.count) pictures in \(clock.now - start)")

        // Every entry, state, theme and size has its file, a 2x sRGB PNG of its size that is
        // not one flat colour.
        for spec in CCCatalog.pictures {
            if let problem = CCPictureCheck.problem(with: spec, in: folder), !problems.contains(where: { $0.hasPrefix(spec.file) }) {
                problems.append(problem)
            }
        }

        let index = PictureIndex(
            renderer: "NSHostingView in an NSWindow, drawn with cacheDisplay", scale: CCPicture.scale,
            colorSpace: "sRGB", macOS: macOSVersion, files: files)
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
            fail("\(problems.count) of \(CCCatalog.pictures.count) pictures failed")
            return 1
        }
        say("checked \(CCCatalog.pictures.count) pictures: every one is there, 2x sRGB, and none is one flat colour")
        return 0
    }

    /// Opens a state in its window at the screen's minimum size, as the pictures draw it,
    /// says the window's number and the picture it matches, and keeps it open.
    static func openLive(_ id: String, options: Options) async -> Int32 {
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
        let window = CCScreenRenderer.window(entry.screen, theme: options.theme, size: size, content: state.view())
        await CCScreenRenderer.settle(for: .seconds(1))
        let spec = CCPictureSpec(
            screen: id, state: state.name, theme: options.theme, size: CCPictureSpec.minimum, points: size)
        say("window \(window.windowNumber) \(spec.file)")
        try? await Task.sleep(for: .seconds(options.seconds))
        window.close()
        return 0
    }

    static var macOSVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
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
