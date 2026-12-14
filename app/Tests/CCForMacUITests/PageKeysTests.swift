import AppKit
import CCBoardView
import CCFixtures
import CCForMacUI
import CCStudioModel
import Foundation
import Testing

/// The Studio's pages with the keyboard only (CC-21, criterion 4): Return on a row opens its
/// page, focus lands on the page's title, ⌘[ and Escape go back, Tab reaches every control
/// of a page in reading order, and VoiceOver reads the title and each part's title as
/// headings. In ``WindowTests``, whose tests run one at a time, pressed with the key helper.
extension WindowTests {
    @Test func returnOnARowOpensItsPageWithFocusOnItsTitleAndCommandBracketAndEscapeGoBack() async throws {
        let counts = try #require(CCStudioStates.state(named: "counts"))
        let studio = NavigatingStudio(counts)
        let order = readingOrder(of: studio.screen)
        let row = try #require(order.firstIndex { press in
            if case .action(.open(.task)) = press { return true }
            return false
        })
        guard case .action(.open(let opened)) = order[row] else { return }
        try await withStudio(studio, named: "counts, navigating") { keys in
            guard try fullKeyboardAccess() else { return }
            // Focus starts on the first board: Tab to the first task's row, and Return.
            for _ in 0..<row {
                await keys.press(.tab)
            }
            await keys.press(.return)
            _ = await poll(within: .seconds(2)) { studio.model.state.page != nil }
            #expect(studio.model.state.page == opened, "Return on the row opened \(String(describing: studio.model.state.page)): \(keys.diagnosis)")
            let page = try #require(studio.screen.page)
            await CCScreenRenderer.settle(for: .milliseconds(300))
            // Focus is on the title: the next Tab reaches the first control after it, the plan.
            let order = pageOrder(of: studio.screen)
            let title = try #require(order.firstIndex(of: nil))
            try #require(order.count > title + 1, "\(page.title) has no control after its title")
            let after = try #require(order[title + 1])
            guard case .action(.open(let plan)) = after else {
                Issue.record("the first control after the title is \(after)")
                return
            }
            studio.presses = []
            await keys.press(.tab)
            await keys.press(.space)
            _ = await poll(within: .seconds(2)) { !studio.presses.isEmpty }
            #expect(studio.presses == [after], "the Tab after \(page.title) opened reached \(studio.presses): \(keys.diagnosis)")
            report("Return opened \(opened); the Tab after it pressed \(studio.presses)")
            // Space on the plan opened the plan's page over the task's: ⌘[ goes back to the task.
            #expect(studio.model.state.page == plan)
            await keys.press(.leftBracket, modifiers: .command)
            _ = await poll(within: .seconds(2)) { studio.model.state.page == opened }
            #expect(studio.model.state.page == opened, "⌘[ left \(String(describing: studio.model.state.page))")
            // Caps Lock on changes nothing, and Escape goes back to the room.
            await keys.press(.escape, modifiers: .capsLock)
            _ = await poll(within: .seconds(2)) { studio.model.state.page == nil }
            #expect(studio.model.state.page == nil && studio.screen.room?.board == CCStudioStates.commitcycle)
            // In the room, Escape and ⌘[ do nothing.
            await keys.press(.escape)
            await keys.press(.leftBracket, modifiers: .command)
            #expect(studio.model.state.page == nil && studio.screen.room != nil)
        }
    }

    @Test func tabReachesEveryControlOfEachPageInReadingOrderFromItsTitle() async throws {
        guard try fullKeyboardAccess() else { return }
        for kind in PageFixtures.Kind.allCases {
            for name in ["content", "unreachable"] {
                let studio = RecordedStudio(PageFixtures.state(kind, name))
                let expected = pageOrder(of: studio.screen)
                let title = try #require(expected.firstIndex(of: nil))
                // From the title, round the window and back to it.
                let visited = Array(expected[(title + 1)...] + expected[...title])
                try await withStudio(studio, named: "\(kind) \(name)") { keys in
                    await CCScreenRenderer.settle(for: .milliseconds(300))
                    let start = stop(keys.focus)
                    var stops: [(frame: CGRect?, presses: [StudioPress])] = []
                    for press in visited {
                        await keys.press(.tab)
                        let frame = stop(keys.focus)
                        let pressed = studio.presses.count
                        // Space on the title would do nothing, or scroll: it is not pressed.
                        if press != nil { await keys.press(.space) }
                        stops.append((frame, Array(studio.presses[pressed...])))
                    }
                    let walk = stops.enumerated().map { "\($0.offset): \(describe($0.element.frame)): \($0.element.presses)" }.joined(separator: "\n")
                    #expect(stops.map(\.presses) == visited.map { $0.map { [$0] } ?? [] }, "\(kind) \(name):\n\(walk)\nexpected \(visited)")
                    // Focus was on the title as the page opened, and Tab came back to it.
                    #expect(start != nil && stops.last?.frame == start, "\(kind) \(name): focus opened at \(describe(start)), and the round ended at \(describe(stops.last?.frame))")
                    report("\(kind) \(name): \(visited.count) stops in reading order from the title, at \(describe(start))")
                }
            }
        }
    }

    @Test func voiceOverReadsThePagesTitleAndEachPartsTitleAsHeadings() async throws {
        for kind in PageFixtures.Kind.allCases {
            let state = PageFixtures.state(kind, "content")
            let model = CCStudioStates.model(state)
            let page = try #require(model.screen.page)
            try await withStudio(model, named: "\(kind) content, VoiceOver") { keys in
                await CCScreenRenderer.settle(for: .milliseconds(300))
                let elements = accessibilityElements(in: keys.window)
                let headings = elements.filter(\.isHeading).map(\.label)
                #expect(headings.contains(page.voiceOver), "\(kind): no heading reads \(page.voiceOver); headings: \(headings)\n\(elements.prefix(80))")
                for section in page.sections {
                    #expect(headings.contains { $0.hasPrefix(section.title) }, "\(kind): no heading reads \(section.title); headings: \(headings)")
                }
                report("\(kind): VoiceOver reads \(headings.count) headings: \(headings.prefix(6))")
            }
        }
    }

    @Test func aSessionOfPagesWritesNoneOfWhatTheyShowToDisk() async throws {
        let texts = PageFixtures.all.flatMap { pageTexts(in: $0.state) }
        try #require(texts.count > 100)
        let before = AppDefaultsDomain.values()
        for (name, state) in PageFixtures.all {
            let studio = NavigatingStudio(state)
            try await withStudio(studio, named: name) { keys in
                // Each row and fact that opens a page, opened, and back again.
                for place in pagePlaces(in: studio.screen).prefix(3) {
                    studio.actions.open(place)
                    await CCScreenRenderer.settle(for: .milliseconds(50))
                    await keys.press(.escape)
                }
                await keys.press(.w, modifiers: .command)
            }
        }
        let after = AppDefaultsDomain.values()
        let written = after.keys.filter { after[$0] != before[$0] }.sorted()
        for key in written where !AppDefaults.owned.contains(key) {
            let reason = AppDefaultsDomain.appKitKeys.first { key.hasPrefix($0.prefix) }?.reason
            #expect(reason != nil, "the session wrote \(key), which is neither the app's key nor one of AppKit's listed")
        }
        for (key, value) in after {
            for text in texts where value.contains(text) {
                Issue.record("the defaults key \(key) holds what a page showed: \(text)")
            }
        }
        var read = 0
        for folder in AppDefaultsDomain.folders() {
            for file in files(under: folder) {
                read += 1
                guard let data = try? Data(contentsOf: file) else { continue }
                for text in texts where data.range(of: Data(text.utf8)) != nil {
                    Issue.record("\(file.path) holds what a page showed: \(text)")
                }
            }
        }
        report("pages: \(PageFixtures.all.count) states opened, \(texts.count) texts looked for in the defaults and \(read) files")
    }
}

/// Every control of a page's screen, in reading order, by what pressing it does, and nil for
/// the title, which takes focus and does nothing: the sidebar, then the page's top bar,
/// Back and its console button, the title, the line's button, and each part's links, rows
/// and console buttons from the top.
@MainActor
func pageOrder(of screen: StudioScreen) -> [StudioPress?] {
    var stops: [StudioPress?] = screen.boards.map { StudioPress.select($0.board) }
    stops.append(.action(.showPairing))
    stops += Appearance.allCases.map { StudioPress.action(.setAppearance($0)) }
    guard let page = screen.page else { return stops }
    stops.append(.back)
    if let console = page.console { stops.append(.action(.open(console.place))) }
    stops.append(nil)
    if let button = page.notice?.button { stops.append(.action(button.action)) }
    for section in page.sections {
        for block in section.blocks {
            switch block {
            case .facts(let facts):
                stops += facts.compactMap { $0.place.map { StudioPress.action(.open($0)) } }
            case .rows(let rows):
                for row in rows {
                    if let place = row.place { stops.append(.action(.open(place))) }
                    if let console = row.console { stops.append(.action(.open(console.place))) }
                }
            default:
                break
            }
        }
    }
    return stops
}

/// Every place inside the app a page's rows and facts open.
@MainActor
func pagePlaces(in screen: StudioScreen) -> [Place] {
    pageOrder(of: screen).compactMap { press in
        if case .action(.open(let place)) = press, place.isInApp { return place }
        return nil
    }
}

/// The words a page shows that came from the board: titles, goals, criteria, notes, paths.
func pageTexts(in state: StudioState) -> [String] {
    state.pages.values.flatMap { page -> [String] in
        var texts: [String] = []
        if let task = page.task {
            texts += [task.title] + [task.goal, task.nonGoals].compactMap { $0 } + task.criteria.rows.map(\.text)
            texts += task.files.rows.map(\.path) + task.history.rows.compactMap(\.note)
            texts += task.note?.parts.flatMap(\.items.rows) ?? []
        }
        texts += page.requests?.rows.map(\.reason) ?? []
        texts += page.zones?.rows.map(\.name) ?? []
        texts += page.plans?.rows.map(\.title) ?? []
        if let plan = page.plan {
            texts += [plan.title] + plan.phases.rows.flatMap { $0.items.rows.map(\.text) }
        }
        // Long enough to be the board's own words, not a word the app writes anyway.
        return texts.filter { $0.count >= 12 }
    }
}

/// A Studio whose presses do what the app's do inside the window: a place opens as the
/// app's model opens it, answered at once with the fixture's read of it, as the core would
/// answer, and Back goes back. Every press is recorded, and nothing leaves the app.
@MainActor
final class NavigatingStudio: StudioViewModel {
    let model: StudioModel
    var presses: [StudioPress] = []
    var onChange: (@MainActor () -> Void)? {
        get { model.onChange }
        set { model.onChange = newValue }
    }

    init(_ state: StudioState) {
        let box = ModelBox()
        let recorded = PressBox()
        model = CCStudioStates.model(
            state,
            actions: StudioActions(
                open: { place in
                    recorded.studio?.presses.append(.action(.open(place)))
                    guard place.isInApp, let model = box.model else { return }
                    model.open(place)
                    if let read = PageFixtures.read(place) { model.received(read) }
                },
                readAgain: { recorded.studio?.presses.append(.action(.readAgain($0))) },
                showPairing: { recorded.studio?.presses.append(.action(.showPairing)) },
                setAppearance: { recorded.studio?.presses.append(.action(.setAppearance($0))) }))
        box.model = model
        recorded.studio = self
    }

    var screen: StudioScreen { model.screen }
    var actions: StudioActions { model.actions }

    func select(_ board: BoardName) {
        presses.append(.select(board))
        model.select(board)
    }

    func showMore(of board: BoardName) {
        presses.append(.showMore(board))
        model.showMore(of: board)
    }

    func back() {
        presses.append(.back)
        model.back()
    }
}

@MainActor
private final class ModelBox {
    weak var model: StudioModel?
}

@MainActor
private final class PressBox {
    weak var studio: NavigatingStudio?
}

/// One element of a window's accessibility tree: its role, what it reads, and whether
/// VoiceOver calls it a heading.
struct AccessibilityElement: CustomStringConvertible {
    let role: String
    let label: String
    let isHeading: Bool

    var description: String { "\(role)\(isHeading ? " (heading)" : ""): \(label)" }
}

/// Every element of a window's accessibility tree, depth first.
@MainActor
func accessibilityElements(in window: NSWindow) -> [AccessibilityElement] {
    var found: [AccessibilityElement] = []
    func visit(_ element: Any, depth: Int) {
        guard depth < 60, let element = element as? NSAccessibilityProtocol else { return }
        let role = (element.accessibilityRole()?.rawValue) ?? ""
        let label = element.accessibilityLabel() ?? (element.accessibilityValue() as? String) ?? element.accessibilityTitle() ?? ""
        let description = element.accessibilityRoleDescription() ?? ""
        let isHeading = role == "AXHeading" || description.lowercased() == "heading"
        found.append(AccessibilityElement(role: role, label: label, isHeading: isHeading))
        for child in element.accessibilityChildren() ?? [] {
            visit(child, depth: depth + 1)
        }
    }
    if let content = window.contentView { visit(content, depth: 0) }
    return found
}

/// A line in the test log, for the run's record of what each key did.
private func report(_ line: String) {
    FileHandle.standardError.write(Data("PageKeys: \(line)\n".utf8))
}
