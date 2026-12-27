import CCDesign
import CCFixtures
import CCStudioModel
import CCTokens
import SwiftUI

/// A Done task's audit record and earlier events (CC-33), which lie below the fold of its
/// page in the Studio's window, drawn alone on its canvas: shown with their buttons, being
/// read, and read with as much as the page holds (``PageFixtures/taskPartsStateNames``).
/// The whole page is the studio-task-history entry's. The data is ``PageFixtures``', which
/// the tests on Linux read too.
public enum CCStudioHistoryPage {
    public static let screen = CCScreen(
        id: "studio-task-history-parts", title: CCStudioPage.screen.title, minimumSize: CCStudioPage.screen.minimumSize)

    public static let entry = CCCatalogEntry(
        screen: screen,
        states: PageFixtures.taskPartsStateNames.map { name in
            CCCatalogState(name) { CCStudioTaskParts(model: CCStudioStates.model(PageFixtures.taskPartsState(name))) }
        },
        showsFocus: true)
}

/// A task's page's audit record and history, alone on the window's canvas: the history's
/// last three events, and what follows them. Taller than the window, as in the state with as
/// much as the page holds, they run on past its foot, top first, as the page's scroll view
/// shows them; they never rise into the band at the window's top (CC-44).
struct CCStudioTaskParts: View {
    let model: StudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space6) {
            ForEach(Self.parts(of: model.screen.page)) { section in
                StudioPageSection(section: section, actions: .none)
            }
        }
        .padding(CCSpace.space6)
        // As tall as the window, not as the parts: a frame with no minimum takes its content's
        // height, and the window centred what ran past its foot, half of it over the band.
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .background(CCColor.canvas)
    }

    /// The audit record and the history, the history's rows cut to its last three.
    static func parts(of page: PageScreen?) -> [PageSection] {
        (page?.sections ?? []).compactMap { section -> PageSection? in
            switch section.id {
            case "audits": return section
            case "history":
                let blocks = section.blocks.map { block -> PageBlock in
                    if case .rows(let rows) = block { return .rows(Array(rows.suffix(3))) }
                    return block
                }
                return PageSection(id: section.id, title: section.title, count: section.count, chip: section.chip, blocks: blocks)
            default: return nil
            }
        }
    }
}
