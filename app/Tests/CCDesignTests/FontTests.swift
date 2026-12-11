import AppKit
import CCDesign
import CCTokens
import CoreText
import Foundation
import Testing

/// The bundled fonts register, and every face and type style resolves to them: no text
/// falls back to another font.
@Suite(.serialized) struct FontTests {
    @Test func registersTheVendoredFontsAndResolvesEveryFace() async throws {
        let outcome = await CCFontRegistry.register(fontsIn: vendoredFonts)
        #expect(outcome.errors == [])
        #expect(outcome.missing == [])
        #expect(outcome.resolved == CCFontFace.allCases)
        #expect(outcome.isComplete)
        for face in CCFontFace.allCases {
            let font = try #require(CCFontRegistry.font(face, size: CCTextStyle.body.size), "\(face.postScriptName) falls back")
            #expect(font.fontName == face.postScriptName)
            #expect(font.familyName == face.family)
            // From the vendored file, not from a copy installed on the machine.
            let url = try #require(CTFontCopyAttribute(font as CTFont, kCTFontURLAttribute) as? URL)
            let file = vendoredFonts.appendingPathComponent(face.fileName)
            #expect(url.resolvingSymlinksInPath().path == file.resolvingSymlinksInPath().path)
        }
    }

    @Test func registeringAgainIsNoError() async {
        _ = await CCFontRegistry.register(fontsIn: vendoredFonts)
        let again = await CCFontRegistry.register(fontsIn: vendoredFonts)
        #expect(again.errors == [])
        #expect(again.isComplete)
    }

    @Test func everyTypeStyleResolvesWithoutFallingBack() async throws {
        _ = await CCFontRegistry.register(fontsIn: vendoredFonts)
        for token in CCTypeStyleToken.allCases {
            let style = CCTextStyle(token)
            let font = style.nsFont
            #expect(font.pointSize == CGFloat(token.style.size.value.light), "\(token.rawValue)")
            if let face = token.style.face {
                #expect(font.fontName == face.postScriptName, "\(token.rawValue) fell back to \(font.fontName)")
            } else {
                // font-mono: JetBrains Mono where it is installed, else the system's monospace.
                #expect(font.isFixedPitch, "\(token.rawValue) is \(font.fontName), which is not monospaced")
            }
        }
        // Every PostScript name the type styles use is one of the bundled faces.
        let used = Set(CCTypeStyleToken.allCases.compactMap { $0.style.face })
        #expect(used == [.plusJakartaSansRegular, .plusJakartaSansMedium])
    }

    @Test func styleMetricsComeFromTheTokens() async throws {
        _ = await CCFontRegistry.register(fontsIn: vendoredFonts)
        let h1 = CCTextStyle.h1
        #expect(h1.size == CGFloat.cc(.fsH1))
        #expect(abs(h1.tracking - CGFloat(-0.02) * CGFloat.cc(.fsH1)) < 1e-9)
        // lh-tight is under the font's own line height, which SwiftUI keeps.
        #expect(h1.lineSpacing == 0)
        let body = CCTextStyle.body
        #expect(abs(body.lineHeight - CGFloat.cc(.fsBody) * CGFloat(Double.cc(.lhNormal))) < 1e-9)
        // Plus Jakarta Sans sets lines 1.26 em apart (hhea: 1038 up, 222 down, no gap).
        let font = body.nsFont
        #expect(abs((font.ascender - font.descender + font.leading) - 1.26 * body.size) < 0.05)
        #expect(abs(body.lineSpacing - (body.lineHeight - 1.26 * body.size)) < 0.05)
        #expect(CCTextStyle.micro.style.uppercase)
        let attributes = body.attributes
        #expect((attributes[.font] as? NSFont)?.fontName == CCFontFace.plusJakartaSansRegular.postScriptName)
        #expect((attributes[.paragraphStyle] as? NSParagraphStyle)?.minimumLineHeight == body.lineHeight)
    }

    /// Even when the fonts resolve, from a folder registered before or a copy installed on
    /// the Mac, a folder without them is no complete registration.
    @Test func aFolderWithoutTheFontsIsReported() async {
        _ = await CCFontRegistry.register(fontsIn: vendoredFonts)
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let outcome = await CCFontRegistry.register(fontsIn: empty)
        #expect(outcome.errors.count == CCFontFace.allCases.count)
        #expect(outcome.resolved == [])
        #expect(outcome.missing == CCFontFace.allCases)
        #expect(!outcome.isComplete)
    }
}
