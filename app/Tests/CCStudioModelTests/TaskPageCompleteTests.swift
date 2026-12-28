import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// The task page complete (CC-73): a pull request opens on github.com only through the GitHub
/// link, and only one the core found to be that number's of the board's repository; every file,
/// related task, overlap and a file's task shows, a page at a time; the history pages back to
/// the first event and shows the newest again; the board's overlaps for the task, each opening
/// its task; and the overlaps a new task's or a scoping's answer names.
@Suite @MainActor struct TaskPageCompleteTests {
    static let context = StudioFixtures.model(StudioState()).context
    let app = StudioFixtures.ccApp

    func page(_ state: StudioState) throws -> PageScreen {
        try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
    }

    func page(_ name: String) throws -> PageScreen {
        try page(PageFixtures.state(.task, name))
    }

    /// The task page of `task`, as the core sends it.
    func page(of task: PageView.TaskPage) throws -> PageScreen {
        var state = PageFixtures.state(.task, "content")
        let place = Place.task(app, task.id)
        state.open(place)
        let address = try #require(place.page)
        state.receive(
            PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: StudioFixtures.iso(-9), task: task))
        return try page(state)
    }

    func section(_ page: PageScreen, _ id: String) throws -> PageSection {
        try #require(page.sections.first { $0.id == id }, "\(page.title) has no part \(id): \(page.sections.map(\.id))")
    }

    func rows(_ section: PageSection) -> [PageRow] {
        section.blocks.flatMap { block -> [PageRow] in
            if case .rows(let rows) = block { return rows }
            return []
        }
    }

    func pager(_ section: PageSection) -> PagePager? {
        section.blocks.lazy.compactMap { block -> PagePager? in
            if case .pager(let pager) = block { return pager }
            return nil
        }.first
    }

    func mores(_ section: PageSection) -> [String] {
        section.blocks.compactMap { block in
            if case .more(let text) = block { return text }
            return nil
        }
    }

    func empties(_ section: PageSection) -> [String] {
        section.blocks.compactMap { block in
            if case .empty(let text) = block { return text }
            return nil
        }
    }

    /// What the app itself says in a part, for what it must not say: its lines over and under
    /// the rows, its empty states, its buttons and its pagers; not the board's words in the rows.
    func copy(_ section: PageSection) -> [String] {
        section.blocks.flatMap { block -> [String] in
            switch block {
            case .more(let text), .empty(let text), .text(let text), .subheading(let text): [text]
            case .button(let button): [button.label]
            case .pager(let pager): [pager.label]
            default: []
            }
        }
    }

    /// The parts of a task's page this task completes.
    static let lists = ["files", "related", "overlaps", "history", "prs"]

    /// What the app itself says in those parts of a page, for what it must not say.
    func words(_ page: PageScreen) -> String {
        page.sections.filter { Self.lists.contains($0.id) }.flatMap { [$0.title] + copy($0) }.joined(separator: "\n")
    }

    // MARK: - Pull requests

    @Test func aPullRequestOfTheBoardsRepositoryOpensOnGitHubAndAnyOtherIsText() throws {
        let prs = try section(try page("linked-prs"), "prs")
        let shown = rows(prs)
        #expect(shown.map(\.eyebrow) == ["#88", "#86", "#85"])
        // #88 and #86: the core found their addresses to be the board's repository's on github.com.
        let link = try #require(shown[0].links.first)
        #expect(shown[0].links.count == 1)
        #expect(link.text == "#88" && link.hint == GitHubLink.opens)
        #expect(link.voiceOver == "Pull request 88 on GitHub. Opens github.com in your browser")
        guard case .githubLink(let github) = link.place else {
            Issue.record("#88 opens \(link.place), not a GitHub link")
            return
        }
        #expect(github == GitHubLink(board: app, repository: "pow/cc-app", target: .pullRequest(88)))
        #expect(github.url.absoluteString == "https://github.com/pow/cc-app/pull/88")
        #expect(!link.place.isInApp)
        #expect(shown[1].links.map(\.place) == [.githubLink(try #require(GitHubLink(board: app, repository: "pow/cc-app", target: .pullRequest(86))))])
        // #85: its address is not that, and it is text, which opens nothing.
        #expect(shown[2].links.isEmpty && shown[2].place == nil)
        // No row opens anything else outside the app.
        #expect(shown.allSatisfy { $0.place == nil })
    }

    @Test func noRepositoryOrOneGitHubCouldNotHaveLinksNoPullRequest() throws {
        var task = PageFixtures.completeTaskPage("linked-prs")
        for repo in [nil, "not a repository", "pow/cc-app/pull", "-pow/cc-app"] as [String?] {
            task.repo = repo
            let prs = try section(try page(of: task), "prs")
            #expect(rows(prs).allSatisfy { $0.links.isEmpty }, "\(String(describing: repo))")
        }
        // A core before CC-73 marks none linked: the rows are text, as they were.
        task.repo = "pow/cc-app"
        task.prs.rows = task.prs.rows.map { pr in
            var pr = pr
            pr.linked = nil
            return pr
        }
        #expect(rows(try section(try page(of: task), "prs")).allSatisfy { $0.links.isEmpty })
    }

    // MARK: - A page at a time

    @Test func everyFileShowsAPageAtATimeWithPreviousAndNext() throws {
        let place = Place.task(app, "CC-14")
        // The first page of 140: Next.
        let first = try section(try page("long"), "files")
        #expect(rows(first).count == 100 && first.count == "140")
        #expect(pager(first) == PagePager(label: "1–100 of 140 files", showPrevious: nil, showNext: .showMore(place, .rows(.files, from: 100))))
        #expect(mores(first).isEmpty)
        // The second page of 103: Previous only.
        let second = try section(try page("linked-prs"), "files")
        #expect(rows(second).count == 3 && second.count == "103")
        #expect(rows(second).first?.code == ["app/Sources/CCForMacUI/Studio/Pages/A/Folder/Deep/In/The/Tree/PageViewNumber100.swift"])
        #expect(pager(second) == PagePager(label: "101–103 of 103 files", showPrevious: .showMore(place, .rows(.files, from: 0)), showNext: nil))
        // A middle page: both.
        var task = PageFixtures.completeTaskPage("linked-prs")
        task.files = .init(rows: (100..<200).map { PageView.File(path: "f\($0)", status: "M") }, leftOut: 150, from: 100)
        let middle = try section(try page(of: task), "files")
        #expect(
            pager(middle)
                == PagePager(
                    label: "101–200 of 250 files", showPrevious: .showMore(place, .rows(.files, from: 0)),
                    showNext: .showMore(place, .rows(.files, from: 200))))
        // A list of one page: no pager.
        task.files = .init(rows: [PageView.File(path: "a", status: "A")])
        #expect(pager(try section(try page(of: task), "files")) == nil)
    }

    @Test func rowsTheCoreCutFromAPageAreSaidAndThePagerStillCountsEveryRow() throws {
        var task = PageFixtures.completeTaskPage("linked-prs")
        // The core sent 60 of the second page's 100 to fit its line.
        task.files = .init(rows: (100..<160).map { PageView.File(path: "f\($0)", status: "M") }, leftOut: 190, from: 100)
        let files = try section(try page(of: task), "files")
        #expect(mores(files) == ["40 more files on this page not listed here: they did not fit in the core's answer."])
        #expect(pager(files)?.label == "101–160 of 250 files")
        #expect(pager(files)?.showNext == .showMore(.task(app, "CC-14"), .rows(.files, from: 200)))
        #expect(!words(try page(of: task)).contains("console"))
    }

    @Test func everyRelatedTaskShowsFiveAtATime() throws {
        let related = try section(try page("linked-prs"), "related")
        #expect(rows(related).count == 5 && related.count == "10")
        #expect(rows(related).map(\.place) == (30..<35).map { Place.task(app, "CC-\($0)") })
        #expect(
            pager(related)
                == PagePager(label: "1–5 of 10 related tasks", showPrevious: nil, showNext: .showMore(.task(app, "CC-14"), .rows(.related, from: 5))))
        // Five or fewer: no pager, as before.
        let content = try section(try page("content"), "related")
        #expect(pager(content) == nil && mores(content).isEmpty)
    }

    // MARK: - History

    @Test func aLongHistoryPagesBackToItsFirstEventAndShowsItsNewestAgain() throws {
        let place = Place.task(app, "CC-14")
        let page = try page("long-history")
        let history = try section(page, "history")
        #expect(rows(history).count == 200)
        #expect(history.blocks.first == .more("Events newer than these are not listed here."))
        #expect(history.blocks.dropFirst().first == .button(PageButton(label: "Show the newest events", action: .showMore(place, .newest))))
        #expect(history.blocks.last == .button(PageButton(label: "Show earlier events", action: .showMore(place, .history))))
        // Past 200, no word of the console showing the rest: the app pages to the first event.
        #expect(!words(page).contains("console"))
        // The first event reached: no button to page back further, and the newest still shown again.
        var task = PageFixtures.completeTaskPage("long-history")
        task.history.more = false
        let first = try section(try self.page(of: task), "history")
        #expect(first.blocks.last != .button(PageButton(label: "Show earlier events", action: .showMore(place, .history))))
        #expect(first.blocks.contains(.button(PageButton(label: "Show the newest events", action: .showMore(place, .newest)))))
        #expect(!words(try self.page(of: task)).contains("console"))
    }

    @Test func noTaskPageSaysTheConsoleShowsWhatItLeftOut() throws {
        for name in PageFixtures.names(.task) {
            let page = try page(name)
            for section in page.sections where Self.lists.contains(section.id) {
                #expect(!copy(section).joined().contains("console"), "\(name): \(section.id)")
            }
        }
        // Nor a file's page of more than forty tasks.
        let file = try #require(try page(PageFixtures.state(.file, "long")).sections.first { $0.id == "tasks" })
        #expect(!copy(file).joined().contains("console"))
    }

    // MARK: - Overlaps

    @Test func theBoardsOverlapsEachOpenTheirTaskAPageAtATime() throws {
        let page = try page("overlaps")
        let ids = page.sections.map(\.id)
        // After the files the task expects, which they meet.
        #expect(ids.firstIndex(of: "overlaps") == ids.firstIndex(of: "expected-files").map { $0 + 1 })
        let overlaps = try section(page, "overlaps")
        #expect(overlaps.title == "Overlaps" && overlaps.count == "7")
        let shown = rows(overlaps)
        #expect(shown.map(\.eyebrow) == ["CC-72", "CC-73", "CC-70", "CC-69", "CC-66"])
        #expect(shown.map(\.place) == ["CC-72", "CC-73", "CC-70", "CC-69", "CC-66"].map { Place.task(app, $0) })
        #expect(shown[0].title == "The Board page: card flags on every card")
        #expect(shown[0].lines == ["In Progress", "Expects core/src/board/page-view.ts, core/src/protocol/messages.ts and 1 more"])
        #expect(shown[2].lines == ["In Review", "Touched core/src/protocol/messages.ts"])
        #expect(shown[0].voiceOver.hasPrefix("CC-72, The Board page: card flags on every card, In Progress, Expects "))
        #expect(
            pager(overlaps)
                == PagePager(
                    label: "1–5 of 7 overlapping tasks", showPrevious: nil, showNext: .showMore(.task(app, "CC-74"), .rows(.overlaps, from: 5))))
    }

    @Test func overlapsSayWhileTheyAreReadWhyNotAndWhenThereAreNone() throws {
        var task = PageFixtures.completeTaskPage("overlaps")
        task.overlaps = .unread
        #expect(empties(try section(try page(of: task), "overlaps")) == ["Looking for overlaps on pow/cc-app…"])
        task.overlaps = .failed("pow/cc-app has no overlaps route to read.")
        #expect(empties(try section(try page(of: task), "overlaps")) == ["CC could not read the overlaps: pow/cc-app has no overlaps route to read."])
        task.overlaps = .failed("")
        #expect(empties(try section(try page(of: task), "overlaps")) == ["CC could not read the overlaps: pow/cc-app refused the read."])
        // None: the empty state, by whether the task expects files at all.
        task.overlaps = .read(.init(rows: []))
        let none = try section(try page(of: task), "overlaps")
        #expect(empties(none) == ["No other open task expects or touched the files CC-74 expects."] && none.count == nil)
        task.expectedFiles = .init(rows: [])
        #expect(empties(try section(try page(of: task), "overlaps")) == ["CC-74 expects no files, so no task overlaps it."])
        // A core before CC-73 sends none: no part.
        task.overlaps = nil
        #expect(try page(of: task).sections.allSatisfy { $0.id != "overlaps" })
    }

    // MARK: - The overlaps an answer names

    @Test func aNewTasksAndAScopingsAnswerNameTheOverlapsInTheBoardsWords() {
        var made = WriteMade(task: "CC-80")
        made.overlaps = .init(
            rows: [
                PageView.OverlapTask(
                    taskId: "CC-12", title: "The reader", state: "In Progress", paths: .init(rows: ["core/src/a.ts", "core/src/b.ts"], leftOut: 2),
                    how: .expected),
                PageView.OverlapTask(taskId: "CC-13", title: "The pages", state: "In Review", paths: .init(rows: ["core/src/a.ts"]), how: .touched),
            ], leftOut: 3)
        let created = WriteSheetPresenter.sheet(
            ProposedWrite(board: app, task: .create(title: "The forms", requestedBy: nil)), recorder: nil, state: .done(recordedBy: nil, made: made))
        #expect(
            created.status?.detail
                == """
                It lands unscoped: the four questions come later, at the gate.

                5 open tasks expect or touched the same files: check with them before you start.
                CC-12 · In Progress · expected core/src/a.ts, core/src/b.ts and 2 more · The reader
                CC-13 · In Review · touched core/src/a.ts · The pages
                and 3 more: the task's page lists them.
                """)
        made.overlaps = .init(rows: [made.overlaps!.rows[1]])
        let scoped = WriteSheetPresenter.sheet(
            ProposedWrite(board: app, task: .scope(title: "The forms", fields: BoardWrite.TaskScope(task: "CC-80", nonGoals: ""))), recorder: nil,
            state: .done(recordedBy: nil, made: made))
        #expect(
            scoped.status?.detail
                == """
                The page shows it after the board's next read.

                1 open task expects or touched the same files: check with it before you start.
                CC-13 · In Review · touched core/src/a.ts · The pages
                """)
        // None named: the detail alone.
        made.overlaps = nil
        let alone = WriteSheetPresenter.sheet(
            ProposedWrite(board: app, task: .create(title: "The forms", requestedBy: nil)), recorder: nil, state: .done(recordedBy: nil, made: made))
        #expect(alone.status?.detail == "It lands unscoped: the four questions come later, at the gate.")
    }
}
