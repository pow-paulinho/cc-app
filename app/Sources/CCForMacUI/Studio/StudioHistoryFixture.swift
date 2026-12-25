import CCDesign
import CCFixtures
import CCStudioModel
import CCTokens
import SwiftUI

/// The states of CC-33's pages beyond the eight every page is drawn in
/// (``PageFixtures/historyStateNames``): the audit trail filtered on its second page and
/// matching nothing, and a path the core would not send, each the Studio's window; and a Done
/// task's audit record and earlier events, shown, being read and read, each those two parts
/// of its page alone, as they lie below the fold of the window. The data is
/// ``PageFixtures``', which the tests on Linux read too.
public enum CCStudioHistoryPage {
    public static let screen = CCScreen(id: "studio-history", title: CCStudioPage.screen.title, minimumSize: CCStudioPage.screen.minimumSize)

    public static let entry = CCCatalogEntry(
        screen: screen,
        states: PageFixtures.historyStateNames.map { name in
            CCCatalogState(name) {
                if name.hasPrefix("task-") {
                    CCStudioTaskParts(model: CCStudioStates.model(PageFixtures.historyState(name)))
                } else {
                    CCStudioView(model: CCStudioStates.model(PageFixtures.historyState(name)))
                }
            }
        },
        showsFocus: true)
}

/// A task's page's audit record and history, alone on the window's canvas: the history's
/// last three events, and what follows them.
struct CCStudioTaskParts: View {
    let model: StudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space6) {
            ForEach(Self.parts(of: model.screen.page)) { section in
                StudioPageSection(section: section, actions: .none)
            }
        }
        .padding(CCSpace.space6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
