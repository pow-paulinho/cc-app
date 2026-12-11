import CCForMacUI
import CCTokens
import CoreGraphics
import Foundation
import Testing

/// The catalog RenderScreens draws, and the check it makes of every file it writes.
@Suite struct CatalogTests {
    @Test func theSpecimenAndTheCanaryComeFirst() {
        #expect(CCCatalog.entries.map(\.screen.id).prefix(2) == ["specimen", "canary"])
        #expect(CCSpecimen.entry.states.map(\.name) == ["colours", "type", "shapes", "icons"])
        #expect(CCCanary.entry.states.map(\.name) == ["default"])
    }

    @Test func everyScreenAndStateHasANameOfItsOwnThatAFileCanTake() {
        let ids = CCCatalog.entries.map(\.screen.id)
        #expect(Set(ids).count == ids.count)
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        for entry in CCCatalog.entries {
            #expect(!entry.states.isEmpty, "\(entry.id) has no state")
            let names = entry.states.map(\.name)
            #expect(Set(names).count == names.count, "\(entry.id): \(names)")
            for name in [entry.screen.id] + names {
                #expect(!name.isEmpty && Set(name).isSubset(of: allowed), "\(name)")
            }
            #expect(!entry.screen.title.isEmpty)
            let minimum = entry.screen.minimumSize
            #expect(minimum.width > 0 && minimum.height > 0)
            #expect(minimum.width <= CCCatalog.wideSize.width && minimum.height <= CCCatalog.wideSize.height)
        }
    }

    @Test func everyStateIsDrawnInBothThemesAtBothSizes() {
        let pictures = CCCatalog.pictures
        let states = CCCatalog.entries.reduce(0) { $0 + $1.states.count }
        #expect(pictures.count == states * 2 * 2)
        #expect(Set(pictures.map(\.file)).count == pictures.count)
        let first = pictures.prefix(4).map(\.file)
        #expect(first == [
            "specimen-colours-light-minimum.png", "specimen-colours-light-1440x960.png",
            "specimen-colours-dark-minimum.png", "specimen-colours-dark-1440x960.png",
        ])
        let wide = pictures[1]
        #expect(wide.pixelWidth == 2880 && wide.pixelHeight == 1920)
    }
}

/// The check fails a file that is missing, one flat colour, of another size or not sRGB,
/// and passes one that shows something.
@Suite struct PictureCheckTests {
    let spec = CCPictureSpec(
        screen: "planted", state: "case", theme: .light, size: CCPictureSpec.minimum, points: CGSize(width: 8, height: 4))

    @Test func aMissingFileFails() throws {
        let folder = try temporaryFolder()
        #expect(CCPictureCheck.problem(with: spec, in: folder) == "planted-case-light-minimum.png: no file")
    }

    @Test func aFlatFileFailsAndOneThatShowsSomethingPasses() throws {
        let folder = try temporaryFolder()
        try CCPicture(image: try image(width: 16, height: 8, marked: false), points: spec.points)
            .write(to: folder.appendingPathComponent(spec.file))
        let flat = CCPictureCheck.problem(with: spec, in: folder)
        #expect(flat?.contains("one flat colour") == true, "\(flat ?? "no problem")")

        try CCPicture(image: try image(width: 16, height: 8, marked: true), points: spec.points)
            .write(to: folder.appendingPathComponent(spec.file))
        #expect(CCPictureCheck.problem(with: spec, in: folder) == nil)
    }

    @Test func aFileOfAnotherSizeFails() throws {
        let folder = try temporaryFolder()
        try CCPicture(image: try image(width: 8, height: 4, marked: true), points: spec.points)
            .write(to: folder.appendingPathComponent(spec.file))
        let problem = CCPictureCheck.problem(with: spec, in: folder)
        #expect(problem == "planted-case-light-minimum.png: 8x4 pixels, not 16x8")
    }

    @Test func aFileInAnotherColourSpaceFails() throws {
        let folder = try temporaryFolder()
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        try CCPicture(image: try image(width: 16, height: 8, marked: true, in: space), points: spec.points)
            .write(to: folder.appendingPathComponent(spec.file))
        #expect(CCPictureCheck.problem(with: spec, in: folder) == "planted-case-light-minimum.png: not sRGB")
    }

    @Test func aFileThatIsNoPNGFails() throws {
        let folder = try temporaryFolder()
        try Data("not a picture".utf8).write(to: folder.appendingPathComponent(spec.file))
        let problem = CCPictureCheck.problem(with: spec, in: folder)
        #expect(problem == "planted-case-light-minimum.png: not a PNG ImageIO can read")
    }

    /// An image of one grey, with one pixel of another when `marked`.
    private func image(width: Int, height: Int, marked: Bool, in space: CGColorSpace? = nil) throws -> CGImage {
        let space = try #require(space ?? CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if marked {
            context.setFillColor(CGColor(gray: 0.1, alpha: 1))
            context.fill(CGRect(x: 1, y: 1, width: 1, height: 1))
        }
        return try #require(context.makeImage())
    }
}
