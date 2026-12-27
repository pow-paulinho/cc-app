import AppKit
import ApplicationServices
import CCBoardView
import CCFixtures
import CCForMacUI
import CCStudioModel
import Foundation
import Testing
import os

/// The Studio's pages with the keyboard only (CC-21, criterion 4): Return on a row opens its
/// page, focus lands on the page's title, ⌘[ and Escape go back, and back in the room focus
/// is on the row that opened the page; Tab reaches every control of a page in reading
/// order, and VoiceOver reads the title and each part's title as headings. In
/// ``WindowTests``, whose tests run one at a time, pressed with the key helper.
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
            // From Return on, each step the Studio takes to give focus, and each change of the
            // window's first responder with the calls that made it, for the record.
            let responders = ResponderRecord(window: keys.window)
            CCStudioFocusTrace.record = { [weak responders] line in responders?.note(line) }
            defer {
                CCStudioFocusTrace.record = nil
                responders.stop()
            }
            await keys.press(.return)
            _ = await poll(within: waitLimit) { studio.model.state.page != nil }
            #expect(studio.model.state.page == opened, "Return on the row opened \(String(describing: studio.model.state.page)): \(keys.diagnosis)")
            let page = try #require(studio.screen.page)
            // Where focus is as the page settles, every 50 ms, for the record of a run that fails.
            var settling: [String] = []
            for _ in 0..<6 {
                settling.append(describe(stop(keys.focus)))
                await CCScreenRenderer.settle(for: .milliseconds(50))
            }
            report("after Return, focus every 50 ms: \(settling.joined(separator: ", ")), then \(keys.focus)")
            report("after Return, \(focusRecord(in: keys.window))")
            report("after Return, step by step:\n\(responders.lines.joined(separator: "\n"))")
            responders.clear()
            // Focus is on the title: the next Tab reaches the first control after it, a task's
            // Copy prompt since CC-35, whose Space the studio records and does nothing else
            // with; and Tab on from there, the first control that opens a page in the app, the
            // plan.
            let order = pageOrder(of: studio.screen)
            let title = try #require(order.firstIndex(of: nil))
            try #require(order.count > title + 1, "\(page.title) has no control after its title")
            let after = try #require(order[title + 1])
            let opening = try #require(
                order.indices.first { index in
                    guard index > title, case .action(.open(let place)) = order[index] else { return false }
                    return place.isInApp
                },
                "\(page.title) has no control after its title that opens a page in the app: \(order)")
            let opener = try #require(order[opening])
            guard case .action(.open(let plan)) = opener else { return }
            studio.presses = []
            await keys.press(.tab)
            await keys.press(.space)
            _ = await poll(within: waitLimit) { !studio.presses.isEmpty }
            #expect(studio.presses == [after], "the Tab after \(page.title) opened reached \(studio.presses): \(keys.diagnosis)")
            report("Return opened \(opened); the Tab after it pressed \(studio.presses)")
            if opening > title + 1 {
                // On to the plan: a Tab for each control after the first, and Space.
                studio.presses = []
                for _ in (title + 2)...opening {
                    await keys.press(.tab)
                }
                await keys.press(.space)
                _ = await poll(within: waitLimit) { !studio.presses.isEmpty }
                #expect(
                    studio.presses == [opener],
                    "\(opening - title - 1) Tabs on from \(after) reached \(studio.presses): \(keys.diagnosis)")
                report("\(opening - title - 1) Tabs on from it, Space pressed \(studio.presses)")
            }
            // Space on the plan opened the plan's page over the task's: ⌘[ goes back to the task.
            _ = await poll(within: waitLimit) { studio.model.state.page == plan }
            #expect(studio.model.state.page == plan)
            // Where focus is on a page that took another's place, for the record: the plan's,
            // and the task's again after ⌘[.
            await CCScreenRenderer.settle(for: .milliseconds(200))
            report("Space opened \(plan); focus at \(describe(stop(keys.focus)))")
            await keys.press(.leftBracket, modifiers: .command)
            _ = await poll(within: waitLimit) { studio.model.state.page == opened }
            #expect(studio.model.state.page == opened, "⌘[ left \(String(describing: studio.model.state.page))")
            await CCScreenRenderer.settle(for: .milliseconds(200))
            report("⌘[ went back to \(opened); focus at \(describe(stop(keys.focus)))")
            // Caps Lock on changes nothing, and Escape goes back to the room.
            await keys.press(.escape, modifiers: .capsLock)
            _ = await poll(within: waitLimit) { studio.model.state.page == nil }
            #expect(studio.model.state.page == nil && studio.screen.room?.board == CCStudioStates.commitcycle)
            // Focus is back on the row that opened the task: Space there opens it again.
            await CCScreenRenderer.settle(for: .milliseconds(300))
            report("back in the room, focus at \(describe(stop(keys.focus)))")
            report("after ⌘[ and Escape, step by step:\n\(responders.lines.joined(separator: "\n"))")
            studio.presses = []
            await keys.press(.space)
            _ = await poll(within: waitLimit) { !studio.presses.isEmpty }
            #expect(studio.presses == [.action(.open(opened))], "Space back in the room pressed \(studio.presses): \(keys.diagnosis)")
            #expect(studio.model.state.page == opened)
            report("Back in the room, Space pressed \(studio.presses)")
            await keys.press(.escape)
            _ = await poll(within: waitLimit) { studio.model.state.page == nil }
            // In the room, Escape and ⌘[ do nothing.
            await keys.press(.escape)
            await keys.press(.leftBracket, modifiers: .command)
            #expect(studio.model.state.page == nil && studio.screen.room != nil)
        }
    }

    /// The Studio gives focus to the page's title as the page opens, and to the row as Back
    /// closes it, a few times over a fifth of a second: never again once the person pressed a
    /// key. A Tab right after Return, or after Escape, stays where it put focus.
    @Test func aTabRightAfterReturnOrEscapeStaysWhereItPutFocus() async throws {
        let counts = try #require(CCStudioStates.state(named: "counts"))
        let studio = NavigatingStudio(counts)
        let order = readingOrder(of: studio.screen)
        let row = try #require(order.firstIndex { press in
            if case .action(.open(.task)) = press { return true }
            return false
        })
        guard case .action(.open(let opened)) = order[row] else { return }
        try await withStudio(studio, named: "counts, a quick Tab") { keys in
            guard try fullKeyboardAccess() else { return }
            for _ in 0..<row {
                await keys.press(.tab)
            }
            let responders = ResponderRecord(window: keys.window)
            CCStudioFocusTrace.record = { [weak responders] line in responders?.note(line) }
            defer {
                CCStudioFocusTrace.record = nil
                responders.stop()
            }
            // Return, and Tab as the page settles: focus moves once, where Tab put it, and
            // stays there.
            await keys.press(.return, settling: .milliseconds(60))
            #expect(studio.model.state.page == opened, "Return on the row opened \(String(describing: studio.model.state.page))")
            let opening = await tabAtOnce(keys)
            #expect(opening.moved != nil && opening.last == opening.moved, "\(opening)")
            report("Return then Tab at once: \(opening)")
            report("Return then Tab at once, step by step:\n\(responders.lines.joined(separator: "\n"))")
            responders.clear()
            // Escape, and Tab as the room settles: the same.
            await keys.press(.escape, settling: .milliseconds(60))
            #expect(studio.model.state.page == nil, "Escape left \(String(describing: studio.model.state.page))")
            let closing = await tabAtOnce(keys)
            #expect(closing.moved != nil && closing.last == closing.moved, "\(closing)")
            report("Escape then Tab at once: \(closing)")
            report("Escape then Tab at once, step by step:\n\(responders.lines.joined(separator: "\n"))")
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

    @Test func eachPageOpensAtItsTopAndBackShowsThePageUnderItAtItsTopToo() async throws {
        let studio = NavigatingStudio(PageFixtures.state(.plan, "long"))
        let task = try #require(
            pagePlaces(in: studio.screen).last { place in
                if case .task = place { return true }
                return false
            })
        try await withStudio(studio, named: "plan long, scrolled") { keys in
            await CCScreenRenderer.settle(for: .milliseconds(300))
            // A person scrolls the plan down, and clicks a task low on it.
            let plan = try #require(panelScrollView(in: keys.window), "no scroll view on the panel")
            scroll(plan, by: 400)
            await CCScreenRenderer.settle(for: .milliseconds(200))
            let scrolled = distanceFromTop(of: panelScrollView(in: keys.window))
            try #require(scrolled > 100, "the plan did not scroll: \(scrolled)")
            studio.actions.open(task)
            _ = await poll(within: waitLimit) { studio.model.state.page == task }
            await CCScreenRenderer.settle(for: .milliseconds(300))
            let opened = distanceFromTop(of: panelScrollView(in: keys.window))
            #expect(studio.model.state.page == task && opened < 1, "the task opened \(opened) points from its top")
            studio.back()
            await CCScreenRenderer.settle(for: .milliseconds(300))
            let back = distanceFromTop(of: panelScrollView(in: keys.window))
            #expect(studio.model.state.page != task && back < 1, "Back showed the plan \(back) points from its top")
            report("the plan scrolled \(scrolled) points; the task opened \(opened) from its top, and Back showed the plan \(back) from its top")
        }
    }

    @Test func voiceOverReadsThePagesTitleAndEachPartsTitleAsHeadings() async throws {
        // The headings have come only through the accessibility API, which macOS opens to a
        // process it trusts. Without that trust, one issue says so and how to give it, and no
        // page opens (CC-70): read in this process alone, each of the twelve waited out the
        // whole wait for headings that never came.
        guard AXIsProcessTrusted() else {
            Issue.record(
                """
                macOS does not trust this process for Accessibility, so VoiceOver's reading of the pages was not \
                tried: in System Settings › Privacy & Security › Accessibility, turn on the app the tests run in, \
                such as Terminal, then run them again
                """)
            return
        }
        for kind in PageFixtures.Kind.allCases {
            let state = PageFixtures.state(kind, "content")
            let model = CCStudioStates.model(state)
            let page = try #require(model.screen.page)
            try await withStudio(model, named: "\(kind) content, VoiceOver") { keys in
                await CCScreenRenderer.settle(for: .milliseconds(300))
                let reading = await accessibilityElements(in: keys.window) { found in
                    found.contains { $0.isHeading && $0.label == page.voiceOver }
                }
                let elements = reading.elements
                let headings = elements.filter(\.isHeading).map(\.label)
                #expect(
                    headings.contains(page.voiceOver),
                    "\(kind): no heading reads \(page.voiceOver), read \(reading.how); headings: \(headings)\n\(elements.prefix(80))")
                for section in page.sections {
                    #expect(headings.contains { $0.hasPrefix(section.title) }, "\(kind): no heading reads \(section.title); headings: \(headings)")
                }
                report("\(kind): VoiceOver reads \(headings.count) headings, \(reading.how): \(headings.prefix(6))")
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

/// Where focus was as Tab was pressed, where it went first, and where it was 400 ms later,
/// looked at every 20 ms or so from the moment the Tab was handed on.
struct QuickTab: CustomStringConvertible {
    let before: CGRect?
    let moved: CGRect?
    let last: CGRect?
    let seen: [CGRect?]

    var description: String {
        "focus at \(describe(before)) as Tab was pressed, then \(seen.map(describe).joined(separator: ", "))"
    }
}

/// Presses Tab with no time to settle, and follows where focus goes for 400 ms.
@MainActor
func tabAtOnce(_ keys: WindowKeys) async -> QuickTab {
    let before = stop(keys.focus)
    await keys.press(.tab, settling: .zero)
    var seen: [CGRect?] = []
    let clock = ContinuousClock()
    let end = clock.now.advanced(by: .milliseconds(400))
    while clock.now < end {
        seen.append(stop(keys.focus))
        await CCScreenRenderer.settle(for: .milliseconds(10))
    }
    seen.append(stop(keys.focus))
    return QuickTab(before: before, moved: seen.first(where: { $0 != before }) ?? nil, last: seen.last ?? nil, seen: seen)
}

/// Every control of a page's screen, in reading order, by what pressing it does, and nil for
/// the title, which takes focus and does nothing: the sidebar, with the worlds' switcher
/// after This Mac's buttons while it shows (CC-50, CC-55), and no appearance control since
/// Settings took it (CC-77), then the page's top bar,
/// Back and its console button, the title, the line's button, the plans' steps (CC-39), and
/// each part's links, rows, console buttons, a pending request's Approve and Deny and a plan
/// row's steps from the top. A page's own buttons (CC-38) come after the title, and an item's
/// File a task… after its row, before the row's plan steps.
@MainActor
func pageOrder(of screen: StudioScreen) -> [StudioPress?] {
    var stops: [StudioPress?] = screen.boards.map { StudioPress.select($0.board) }
    stops.append(.action(.showPairing))
    stops.append(.action(.showNotifications))
    stops += (screen.worlds?.options ?? []).map { StudioPress.action($0.intent.action) }
    guard let page = screen.page else { return stops }
    stops.append(.back)
    stops.append(nil)
    // CC-35: a task's Copy prompt and Copy branch, after its chips.
    stops += page.copies.map { StudioPress.action($0.action) }
    // What the page writes inside the app (CC-38), under its title.
    stops += page.actions.map { StudioPress.action($0.action) }
    if let button = page.notice?.button { stops.append(.action(button.action)) }
    stops += (page.plan?.steps ?? []).map { StudioPress.action(.plan($0.step)) }
    for section in page.sections {
        for block in section.blocks {
            switch block {
            case .facts(let facts):
                stops += facts.compactMap { $0.place.map { StudioPress.action(.open($0)) } }
            case .rows(let rows):
                for row in rows {
                    if let place = row.place { stops.append(.action(.open(place))) }
                    // A pending request's Approve and Deny (CC-29), which open the confirmation sheet.
                    stops += row.decisions.map { StudioPress.action(.decide($0.write)) }
                    // Its pull requests and commits on github.com (CC-36).
                    stops += row.links.map { StudioPress.action(.open($0.place)) }
                    // An active plan's item's File a task… (CC-38).
                    stops += row.actions.map { StudioPress.action($0.action) }
                    // A plan row's steps (CC-39).
                    stops += (page.plan?.steps(section: section.id, row: row.id) ?? []).map { StudioPress.action(.plan($0.step)) }
                }
            // CC-33: a search field takes focus and presses nothing, as the title does; its
            // button, a choice, Previous and Next, and a button that reads more, each while on.
            case .search(let search):
                stops.append(nil)
                if search.button != nil, let place = search.place(for: search.text) { stops.append(.action(.open(place))) }
            case .choices(let choices):
                for choice in choices {
                    if let place = choice.place { stops.append(.action(.open(place))) }
                }
            case .pager(let pager):
                // CC-73: a list the page shows a page of steps by what it asks of the page.
                let steps = [pager.previous.map(StudioAction.open) ?? pager.showPrevious, pager.next.map(StudioAction.open) ?? pager.showNext]
                for step in steps {
                    if let action = step { stops.append(.action(action)) }
                }
            // CC-72: a list's Previous and Next, each while it has a page to turn to.
            case .listPager(let pager):
                for step in [pager.previous, pager.next] {
                    if let turn = step { stops.append(.turn(turn)) }
                }
            case .button(let button):
                if !button.isBusy { stops.append(.action(button.action)) }
            // CC-82: a snippet's Copy.
            case .snippet(let snippet):
                if let copy = snippet.copy { stops.append(.action(copy.action)) }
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
            // CC-51: the note whole, and what the board saw of the hand-in.
            texts += [task.note?.text].compactMap { $0 }
            texts += task.packet.map { $0.files.rows.map(\.path) + $0.orphanClaims.rows.map(\.claim) + $0.amended.rows.map(\.reason) } ?? []
        }
        texts += page.requests?.rows.map(\.reason) ?? []
        texts += page.zones?.rows.map(\.name) ?? []
        texts += page.plans?.rows.map(\.title) ?? []
        if let plan = page.plan {
            texts += [plan.title] + plan.phases.rows.flatMap { $0.items.rows.map(\.text) }
        }
        // CC-33: the audit trail's tasks, the files, why each task changed them, and the records.
        texts += page.audit?.rows.rows.map(\.title) ?? []
        texts += page.recentFiles?.rows.rows.map(\.path) ?? []
        texts += page.file?.tasks.rows.compactMap(\.goal) ?? []
        texts += page.task?.audits?.rows.map(\.text) ?? []
        // The zones' owners and the board's settings (CC-34).
        texts += page.owners?.rows.flatMap { $0.waiting.rows.compactMap(\.taskTitle) } ?? []
        texts += [page.settings?.proof.value?.notes].compactMap { $0 }
        if let github = page.github {
            texts += github.needsYou.rows.flatMap { [$0.title] + [$0.refusal].compactMap { $0 } } + github.proofs.rows.map(\.title)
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
                setAppearance: { recorded.studio?.presses.append(.action(.setAppearance($0))) },
                showNotifications: { recorded.studio?.presses.append(.action(.showNotifications)) },
                showMore: { recorded.studio?.presses.append(.action(.showMore($0, $1))) },
                copy: { recorded.studio?.presses.append(.action(.copy($0))) }))
        box.model = model
        recorded.studio = self
    }

    var screen: StudioScreen { model.screen }
    var actions: StudioActions { model.actions }

    func select(_ board: BoardName) {
        presses.append(.select(board))
        model.select(board)
    }

    func showMore(_ list: BoardView.GrowingList, of board: BoardName) {
        presses.append(.showMore(board, list))
        model.showMore(list, of: board)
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
struct AccessibilityElement: CustomStringConvertible, Sendable {
    let role: String
    let roleDescription: String
    let label: String

    init(role: String, roleDescription: String, subrole: String = "", label: String) {
        self.role = role
        self.roleDescription = roleDescription
        self.label = label
        isHeading = role == "AXHeading" || subrole == "AXHeading" || roleDescription.lowercased() == "heading"
    }

    let isHeading: Bool

    var description: String { "\(role) (\(roleDescription))\(isHeading ? " heading" : ""): \(label)" }
}

/// Each change of a window's first responder while it is watched, with the calls that made
/// it, and each step the Studio noted in ``CCStudioFocusTrace``, in order, each with the
/// milliseconds since the watch began: for the record of a run whose focus went astray.
@MainActor
final class ResponderRecord {
    private weak var window: NSWindow?
    private var observation: NSKeyValueObservation?
    private var start = ContinuousClock.now
    private(set) var lines: [String] = []

    init(window: NSWindow) {
        self.window = window
        observation = window.observe(\.firstResponder, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.changed()
            }
        }
    }

    /// A step the Studio took.
    func note(_ line: String) {
        lines.append("\(elapsed) ms: \(line)")
    }

    /// Starts the record again, from now.
    func clear() {
        lines = []
        start = ContinuousClock.now
    }

    func stop() {
        observation?.invalidate()
        observation = nil
    }

    private var elapsed: Int {
        Int((ContinuousClock.now - start) / .milliseconds(1))
    }

    private func changed() {
        let responder = window?.firstResponder
        // The calls that made the change: from AppKit's first frame on, without this
        // record's own, key-value observing's, or the runtime's.
        let calls = Thread.callStackSymbols.compactMap(Self.call)
            .drop { !$0.hasPrefix("AppKit ") }
            .filter { !$0.hasPrefix("Foundation ") && !$0.hasPrefix("libobjc") }
        lines.append("\(elapsed) ms: first responder \(CCStudioFocusTrace.describe(responder)), by \(calls.prefix(18).joined(separator: " < "))")
    }

    /// A frame of a call stack as '<module> <symbol>', from a line of `callStackSymbols`.
    nonisolated private static func call(_ line: String) -> String? {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 4 else { return nil }
        var symbol = parts[3...].joined(separator: " ")
        if let plus = symbol.range(of: " + ", options: .backwards) {
            symbol = String(symbol[..<plus.lowerBound])
        }
        return "\(parts[1]) \(symbol.prefix(120))"
    }
}

/// The views of a window that take focus, where each lies, and the key view loop from the
/// one that has focus: for the record of a run whose focus went astray.
@MainActor
func focusRecord(in window: NSWindow) -> String {
    var root: NSView? = window.contentView
    while let parent = root?.superview { root = parent }
    var takers: [String] = []
    func visit(_ view: NSView) {
        if view.acceptsFirstResponder, takers.count < 40 {
            let notes = (view.canBecomeKeyView ? "" : " not a key view") + (view.isHiddenOrHasHiddenAncestor ? " hidden" : "")
            takers.append("\(type(of: view)) \(describe(view.convert(view.bounds, to: nil)))\(notes)")
        }
        view.subviews.forEach(visit)
    }
    if let root { visit(root) }
    var loop: [String] = []
    var next = (window.firstResponder as? NSView)?.nextValidKeyView
    var seen: Set<ObjectIdentifier> = []
    while let view = next, loop.count < 30, seen.insert(ObjectIdentifier(view)).inserted {
        loop.append(describe(view.convert(view.bounds, to: nil)))
        next = view.nextValidKeyView
    }
    return "views that take focus: \(takers.joined(separator: "; ")); the key view loop from focus: \(loop.joined(separator: " > "))"
}

/// The AppKit scroll view a page's or a room's SwiftUI scroll view stands on: the one on the
/// panel, right of the sidebar, that holds the most.
@MainActor
func panelScrollView(in window: NSWindow) -> NSScrollView? {
    var found: [NSScrollView] = []
    func visit(_ view: NSView) {
        if let scroll = view as? NSScrollView { found.append(scroll) }
        view.subviews.forEach(visit)
    }
    if let content = window.contentView { visit(content) }
    return found
        .filter { $0.convert($0.bounds, to: nil).minX >= CCStudioPage.screen.minimumSize.width / 4 }
        .max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
}

/// Scrolls a scroll view down by `points`, as a person's wheel does.
@MainActor
func scroll(_ scrollView: NSScrollView, by points: CGFloat) {
    let clip = scrollView.contentView
    let flipped = scrollView.documentView?.isFlipped ?? true
    var origin = clip.bounds.origin
    origin.y += flipped ? points : -points
    clip.scroll(to: origin)
    scrollView.reflectScrolledClipView(clip)
}

/// How far down a scroll view shows its content, in points: 0 at its top.
@MainActor
func distanceFromTop(of scrollView: NSScrollView?) -> CGFloat {
    guard let scrollView, let document = scrollView.documentView else { return .infinity }
    let shown = scrollView.contentView.bounds
    return document.isFlipped ? shown.minY : document.frame.height - shown.maxY
}

/// Every element of a window's accessibility tree, depth first, as VoiceOver reads it, and
/// how it was read. SwiftUI builds its part of the tree only once something asks for it:
/// the walk asks, lets the window draw, and asks again until `done` holds, for up to
/// `waitLimit`, through each element's own accessibility methods, or through the attributes of
/// the older protocol where an element answers only those. Failing that, and where macOS
/// trusts this process, it reads the tree through the accessibility API, as VoiceOver does,
/// from another thread while this one answers.
@MainActor
func accessibilityElements(
    in window: NSWindow, until done: ([AccessibilityElement]) -> Bool
) async -> (elements: [AccessibilityElement], how: String) {
    var found = inProcessElements(of: window)
    let clock = ContinuousClock()
    let end = clock.now.advanced(by: waitLimit)
    while !done(found), clock.now < end {
        await CCScreenRenderer.settle(for: .milliseconds(200))
        found = inProcessElements(of: window)
    }
    if done(found) { return (found, "in this process") }
    guard AXIsProcessTrusted() else {
        return (found, "in this process, with \(found.count) elements; the accessibility API was not tried: macOS does not trust this process")
    }
    let read = OSAllocatedUnfairLock<[AccessibilityElement]?>(initialState: nil)
    let pid = ProcessInfo.processInfo.processIdentifier
    let title = window.title
    Thread.detachNewThread {
        let elements = axElements(of: pid, windowTitled: title)
        read.withLock { $0 = elements }
    }
    let deadline = clock.now.advanced(by: waitLimit)
    while read.withLock({ $0 }) == nil, clock.now < deadline {
        await CCScreenRenderer.settle(for: .milliseconds(50))
    }
    guard let api = read.withLock({ $0 }) else {
        return (found, "in this process, with \(found.count) elements; the accessibility API did not answer in \(waitLimit)")
    }
    return (api, "through the accessibility API, \(api.count) elements, after \(found.count) in this process")
}

/// The window's tree, read through the elements' own methods in this process.
@MainActor
private func inProcessElements(of window: NSWindow) -> [AccessibilityElement] {
    var found: [AccessibilityElement] = []
    func visit(_ element: Any, depth: Int) {
        guard depth < 60, found.count < 5_000 else { return }
        if let element = element as? NSAccessibilityProtocol {
            let role = element.accessibilityRole()?.rawValue ?? ""
            let label = [element.accessibilityLabel(), element.accessibilityTitle(), element.accessibilityValue() as? String]
                .compactMap { $0 }.first { !$0.isEmpty } ?? ""
            found.append(
                AccessibilityElement(role: role, roleDescription: element.accessibilityRoleDescription() ?? "", label: label))
            for child in element.accessibilityChildren() ?? [] {
                visit(child, depth: depth + 1)
            }
            return
        }
        // An element that answers only the older protocol, attribute by attribute.
        let selector = NSSelectorFromString("accessibilityAttributeValue:")
        guard let object = element as? NSObject, object.responds(to: selector) else { return }
        func attribute(_ name: String) -> Any? {
            object.perform(selector, with: name)?.takeUnretainedValue()
        }
        let label = ["AXDescription", "AXTitle", "AXValue"].compactMap { attribute($0) as? String }.first { !$0.isEmpty } ?? ""
        found.append(
            AccessibilityElement(
                role: attribute("AXRole") as? String ?? "", roleDescription: attribute("AXRoleDescription") as? String ?? "",
                subrole: attribute("AXSubrole") as? String ?? "", label: label))
        for child in attribute("AXChildren") as? [Any] ?? [] {
            visit(child, depth: depth + 1)
        }
    }
    visit(window, depth: 0)
    return found
}

/// The tree of this process's window titled `title`, read through the accessibility API, as
/// VoiceOver reads it. Off the main thread: the main thread answers.
private func axElements(of pid: pid_t, windowTitled title: String) -> [AccessibilityElement] {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 5)
    func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }
    var found: [AccessibilityElement] = []
    func visit(_ element: AXUIElement, depth: Int) {
        guard depth < 60, found.count < 5_000 else { return }
        let label = [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute]
            .compactMap { attribute(element, $0) as? String }.first { !$0.isEmpty } ?? ""
        found.append(
            AccessibilityElement(
                role: attribute(element, kAXRoleAttribute) as? String ?? "",
                roleDescription: attribute(element, kAXRoleDescriptionAttribute) as? String ?? "",
                subrole: attribute(element, kAXSubroleAttribute) as? String ?? "", label: label))
        for child in attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            visit(child, depth: depth + 1)
        }
    }
    let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
    let window = windows.first { attribute($0, kAXTitleAttribute) as? String == title } ?? windows.first
    if let window { visit(window, depth: 0) }
    return found
}

/// A line in the test log, for the run's record of what each key did.
private func report(_ line: String) {
    FileHandle.standardError.write(Data("PageKeys: \(line)\n".utf8))
}
