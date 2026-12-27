import CCForMacUI
import CoreGraphics
import Testing

/// Where RenderScreens reads each picture's margin for its ground (CC-70): in the Studio's
/// window, the canvas right of the inset panel, which nothing the Studio draws reaches; on
/// every other screen, 16 points in from the left, where it read every picture before.
@Suite struct CatalogMarginTests {
    @Test func everyEntryDrawnInTheStudiosWindowReadsItsMarginRightOfThePanel() {
        let studio = CCStudioPage.screen
        #expect(CCStudioPage.entry.margin == .studio)
        for entry in CCCatalog.entries {
            // The Studio's window: its title and its minimum size, as every entry made with
            // CCCatalogEntry.studio has, whatever it draws in the window.
            let isStudio = entry.screen.title == studio.title && entry.screen.minimumSize == studio.minimumSize
            let expected: CCCatalogMargin = isStudio ? .studio : .leading
            #expect(entry.margin == expected, "\(entry.id) reads its margin at \(entry.margin), not \(expected)")
            // Every one of the Studio's entries shows focus, as CCCatalogEntry.studio makes it.
            if isStudio {
                #expect(entry.showsFocus, "\(entry.id)")
            }
        }
    }

    @Test func theLeadingColumnIsWhereEveryPictureWasReadAndTheStudiosLiesRightOfThePanel() {
        let scale = CCPicture.scale
        for width in [CCStudioPage.screen.minimumSize.width, CCCatalog.wideSize.width] {
            let pixels = Int(width) * scale
            // 16 points in from the left, as RenderScreens read every margin before.
            #expect(CCCatalogMargin.leading.column(inWidth: pixels, scale: scale) == 16 * scale)
            // 6 points in from the right edge: halfway across the 12 points of canvas the panel
            // leaves there, 2 past the 4 its shadow reaches.
            #expect(CCCatalogMargin.studio.column(inWidth: pixels, scale: scale) == pixels - 6 * scale)
        }
    }
}
