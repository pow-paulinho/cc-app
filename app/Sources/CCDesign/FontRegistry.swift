import AppKit
import CCTokens
import CoreText
import Foundation

/// Registers the fonts the app bundles, for this process only, so the type styles find
/// them by PostScript name. make-app.sh copies them into Contents/Resources/Fonts; the
/// app registers them once, at launch.
public enum CCFontRegistry {
    /// What a registration left behind.
    public struct Outcome: Sendable, Equatable {
        /// The faces that now resolve by their PostScript name to their file in the folder.
        public let resolved: [CCFontFace]
        /// The faces that do not: text in them falls back to another font, or to a copy of
        /// the font installed on the Mac.
        public let missing: [CCFontFace]
        /// What Core Text reported, one line per error. A face registered before is not one.
        public let errors: [String]

        /// Every bundled face resolves to its file, and Core Text reported nothing.
        public var isComplete: Bool { missing.isEmpty && errors.isEmpty }
    }

    /// Contents/Resources/Fonts in the app's bundle.
    public static var bundledFontsFolder: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("Fonts", isDirectory: true)
    }

    /// Registers the fonts make-app.sh copied into the bundle.
    public static func registerBundledFonts() async -> Outcome {
        guard let folder = bundledFontsFolder else {
            return outcome(errors: ["the app has no resources folder: it runs outside its bundle"], folder: nil)
        }
        return await register(fontsIn: folder)
    }

    /// Registers each bundled face's TTF in a folder, by the file name tokens.json gives it.
    public static func register(fontsIn folder: URL) async -> Outcome {
        var errors: [String] = []
        var urls: [URL] = []
        for face in CCFontFace.allCases {
            let url = folder.appendingPathComponent(face.fileName)
            if FileManager.default.fileExists(atPath: url.path) {
                urls.append(url)
            } else {
                errors.append("\(face.fileName) is not in \(folder.path)")
            }
        }
        if !urls.isEmpty {
            errors += await registerFontURLs(urls)
        }
        return outcome(errors: errors, folder: folder)
    }

    /// The face's font at a size, only if it is that face: Core Text hands back another font
    /// for a PostScript name it does not know, and AppKit can.
    public static func font(_ face: CCFontFace, size: CGFloat) -> NSFont? {
        guard let font = NSFont(name: face.postScriptName, size: size), font.fontName == face.postScriptName else {
            return nil
        }
        return font
    }

    /// What a registration from `folder` left behind: a face resolves only to its file
    /// there, not to a copy of the font that is installed on the Mac.
    private static func outcome(errors: [String], folder: URL?) -> Outcome {
        // Any size will do to find a face.
        let size = NSFont.systemFontSize
        let resolved = CCFontFace.allCases.filter { face in
            guard let folder, let font = font(face, size: size),
                let url = CTFontCopyAttribute(font as CTFont, kCTFontURLAttribute) as? URL
            else { return false }
            let file = folder.appendingPathComponent(face.fileName)
            return url.resolvingSymlinksInPath().path == file.resolvingSymlinksInPath().path
        }
        let missing = CCFontFace.allCases.filter { !resolved.contains($0) }
        return Outcome(resolved: resolved, missing: missing, errors: errors)
    }

    /// CTFontManagerRegisterFontURLs, waited for: it reports through a handler, which it may
    /// call more than once, and last with `done`.
    private static func registerFontURLs(_ urls: [URL]) async -> [String] {
        await withCheckedContinuation { continuation in
            let report = Report(continuation)
            CTFontManagerRegisterFontURLs(urls as CFArray, .process, true) { errors, done in
                report.add(errors, done: done)
                return true
            }
        }
    }

    /// Collects what the registration handler reports, from whichever thread it runs on,
    /// and resumes the waiting task once, when it is done.
    private final class Report: @unchecked Sendable {
        private let lock = NSLock()
        private var messages: [String] = []
        private var continuation: CheckedContinuation<[String], Never>?

        init(_ continuation: CheckedContinuation<[String], Never>) {
            self.continuation = continuation
        }

        func add(_ errors: CFArray, done: Bool) {
            lock.lock()
            for case let error as NSError in errors as NSArray {
                // A font this process registered before is registered: not an error.
                if error.domain == kCTFontManagerErrorDomain as String,
                    error.code == CTFontManagerError.alreadyRegistered.rawValue {
                    continue
                }
                let files = (error.userInfo[kCTFontManagerErrorFontURLsKey as String] as? [URL]) ?? []
                let names = files.map(\.lastPathComponent).joined(separator: ", ")
                messages.append(names.isEmpty ? error.localizedDescription : "\(names): \(error.localizedDescription)")
            }
            let finished = done ? continuation : nil
            if done { continuation = nil }
            let result = messages
            lock.unlock()
            finished?.resume(returning: result)
        }
    }
}
