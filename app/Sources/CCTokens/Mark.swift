import Foundation

extension CCLogo {
    /// The CC mark alone, the cycle, as the logo's file draws it: the logo's first element,
    /// which lies alone in the square at its left, in the square, its path data and its colour
    /// unchanged. The mark of ``logo`` is the brand's purple, and of ``logoOnDark`` white, as
    /// the menu bar's small-size master is in light and dark. The Island draws it (CC-28).
    public var mark: CCVectorArt {
        CCVectorArt(width: art.height, height: art.height, elements: Array(art.elements.prefix(1)))
    }
}
