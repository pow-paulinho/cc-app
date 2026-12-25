import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// The board's GitHub page and its proof queue, the room's GitHub row and Export, and the
/// GitHub links (CC-36).
@Suite @MainActor struct GithubPageTests {
    static let context = StudioFixtures.model(StudioState()).context
    let board = StudioFixtures.commitcycle
    let space = StudioPresenter.noBreak

    func screen(_ name: String, _ change: ((inout PageView.GithubPage) -> Void)? = nil) throws -> PageScreen {
        var state = PageFixtures.state(.github, name)
        if let change {
            var read = try #require(state.read(.github(board)))
            var page = try #require(read.github)
            change(&page)
            read.github = page
            state.receive(read)
        }
        return try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
    }

    func rows(_ section: PageSection?) -> [PageRow] {
        guard let section else { return [] }
        for case .rows(let rows) in section.blocks { return rows }
        return []
    }

    func facts(_ section: PageSection?) -> [PageFact] {
        guard let section else { return [] }
        for case .facts(let facts) in section.blocks { return facts }
        return []
    }

    func pullRequest(_ number: Int, repository: String = "pow/commitcycle") -> Place {
        .githubLink(GitHubLink(board: board, repository: repository, target: .pullRequest(number))!)
    }

    func commit(_ sha: String) -> Place {
        .githubLink(GitHubLink(board: board, repository: "pow/commitcycle", target: .commit(sha))!)
    }

    @Test func thePageShowsHowTheBoardIsWiredItsCountsWhatNeedsYouAndTheProofQueue() throws {
        let page = try screen("content")
        #expect(page.eyebrow == "pow/commitcycle" && page.title == "GitHub")
        #expect(page.sections.map(\.title) == ["Connection", "On this board", "Needs you", "Waiting for proof"])
        #expect(facts(page.sections[0]).map { "\($0.label): \($0.value)" } == [
            "Repository: pow/commitcycle", "GitHub App: App installed on pow", "Last delivery: 3\(space)min ago",
        ])
        // The console's statuses, in its order and words.
        #expect(facts(page.sections[1]).map { "\($0.label): \($0.value)" } == [
            "Needs you: 2", "Closed on merge: 41", "Paused: 1", "Waiting on a PR: 3", "Merge not verified: 1",
        ])

        let needsYou = rows(page.sections[2])
        #expect(page.sections[2].count == "2")
        #expect(needsYou.map(\.eyebrow) == ["CC-212", "CC-207"])
        #expect(needsYou.map(\.place) == [.task(board, "CC-212"), .task(board, "CC-207")])
        #expect(needsYou[0].lines == [
            "Evidence missing: tests", "The quality gate is \"tests\" and nothing has been attached as evidence.", "Pull request #318",
            "50\(space)min ago",
        ])
        // The console's mark for a merge GitHub has not confirmed.
        #expect(needsYou[1].lines[2] == "Pull request #311 · Not confirmed by GitHub")
        #expect(needsYou[0].chip == Chip(text: "In Review", tone: .info))
        #expect(needsYou[0].links.map(\.place) == [pullRequest(318)])
        #expect(needsYou[0].links.first?.text == "#318")
        #expect(needsYou[0].links.first?.hint == "Opens github.com in your browser")
        #expect(needsYou[0].links.first?.voiceOver == "Pull request 318 on GitHub. Opens github.com in your browser")
        #expect(needsYou[0].voiceOver.hasPrefix("CC-212, Billing export to CSV, In Review. Evidence missing: tests. "))
        #expect(needsYou[0].voiceOver.hasSuffix(". Opens CC-212"))

        let proofs = rows(page.sections[3])
        #expect(page.sections[3].count == "2")
        #expect(proofs.map(\.place) == [.task(board, "CC-198"), .task(board, "CC-201")])
        #expect(proofs[0].lines == [
            "Quality gate: tests · 3 criteria", "A verifier can prove it", "Last proof: fail · agent · with pnpm test · 20\(space)h ago",
            "Pull request #296 · merged 26\(space)h ago",
        ])
        #expect(proofs[0].chip?.text == "Fail" && proofs[0].chip?.tone == .danger)
        #expect(proofs[0].links.map(\.place) == [pullRequest(296), commit("9f2c4e1a7b3d5f60812c4e6a8b0d2f4a6c8e0b1d")])
        #expect(proofs[0].links.map(\.text) == ["#296", "9f2c4e1"])
        #expect(proofs[0].links[1].voiceOver == "Commit 9f2c4e1 on GitHub. Opens github.com in your browser")
        #expect(proofs[1].lines.prefix(3) == ["Quality gate: review · 2 criteria", "A person's call: a verifier leaves it", "No proof left yet"])
        #expect(proofs[1].chip == nil)
        #expect(proofs[0].voiceOver.hasPrefix("CC-198, The machines table lists every key, last proof fail. "))
    }

    @Test func aLongPageSaysWhatItLeavesOutAndCountsPastTheBoardsCap() throws {
        let page = try screen("long")
        #expect(facts(page.sections[1]).first?.value == "1,000+")
        let needsYou = page.sections[2]
        #expect(needsYou.count == "1,000+" && rows(needsYou).count == 50)
        #expect(needsYou.blocks.last == .more("950 more not listed here"))
        // A pull request the core found on another repository opens nothing.
        let other = rows(needsYou)[1]
        #expect(other.links.isEmpty && other.lines.contains("Pull request #1999 · not on the board's repository"))
        let proofs = page.sections[3]
        #expect(proofs.count == nil && rows(proofs).count == 20)
        #expect(proofs.blocks.last == .more("More tasks wait for proof than the 20 listed here."))
        let first = rows(proofs)[0]
        #expect(first.links.count == 8, "four pull requests of the board's repository, each with its commit")
        #expect(first.lines.contains("2 more pull requests not listed here"))
        #expect(first.chip?.text == "Unclear" && first.chip?.tone == .warning)
    }

    @Test func aBoardWiredToNoRepositorySaysSoAndHasNothingToList() throws {
        let page = try screen("empty")
        #expect(facts(page.sections[0]).map(\.value) == ["No repository connected", "App not configured on this board", "None yet"])
        #expect(facts(page.sections[1]).map(\.value) == ["0", "0", "0", "0", "0"])
        #expect(page.sections[2].blocks == [.empty("Nothing here yet.")])
        #expect(page.sections[3].blocks.first.map { if case .empty = $0 { true } else { false } } == true)
        #expect(page.empty == nil)
    }

    @Test func theAppsStatusIsTheConsoles() {
        #expect(PagePresenter.appStatus(.init(configured: false)) == "App not configured on this board")
        #expect(PagePresenter.appStatus(.init(configured: true, installed: false)) == "App not installed")
        #expect(PagePresenter.appStatus(.init(configured: true, installed: nil)) == "App status unknown")
        #expect(PagePresenter.appStatus(.init(configured: true, installed: true)) == "App installed")
        #expect(PageView.GithubStatus.allCases.map(PagePresenter.label) == [
            "Needs you", "Closed on merge", "Paused", "Waiting on a PR", "Merge not verified",
        ])
    }

    @Test func aPullRequestOpensOnGitHubOnlyOnTheRepositoryTheBoardNamesAndOneGitHubCouldHave() throws {
        // No repository: nothing to open, whatever the core said of the rows.
        let unwired = try screen("content") { $0.repo = nil }
        let unwiredRows = unwired.sections.flatMap { rows($0) }
        #expect(unwiredRows.allSatisfy { $0.links.isEmpty })
        #expect(rows(unwired.sections[2])[0].lines.contains("Pull request #318 · not on the board's repository"))
        // A repository GitHub could not have: nothing either.
        let odd = try screen("content") { $0.repo = "pow/.." }
        let oddRows = odd.sections.flatMap { rows($0) }
        #expect(oddRows.allSatisfy { $0.links.isEmpty })
        // Every link of every state is a GitHub link of the board's repository, and each row opens its task.
        for name in ["content", "long"] {
            for row in try screen(name).sections.flatMap({ rows($0) }) {
                if case .task(let of, let id) = row.place { #expect(of == board && row.eyebrow == id) } else { Issue.record("\(row.id) opens no task") }
                for link in row.links {
                    guard case .githubLink(let github) = link.place else {
                        Issue.record("\(row.id): \(link.place)")
                        continue
                    }
                    #expect(github.repository == "pow/commitcycle" && github.board == board && github.url.host == "github.com")
                }
            }
        }
    }

    @Test func theRoomOpensTheGitHubPageAndExportsTheBoard() throws {
        let state = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: StudioFixtures.ccApp)
        let room = try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).room)
        #expect(room.github == LinkRow(text: "GitHub", voiceOver: "GitHub: what merged, what needs you, and the proof queue", place: .github(StudioFixtures.ccApp)))
        let export = try #require(room.export)
        #expect(export.label == "Export" && !export.isBusy && export.isEnabled && export.line == nil)
        #expect(export.help == "Download every task, its history and the files it touched as one Markdown file")
        #expect(export.voiceOver == "Export pow/cc-app: download every task, its history and the files it touched as one Markdown file")
        #expect(export.action == .exportBoard(StudioFixtures.ccApp))

        var exporting = state
        exporting.exportChanged(StudioFixtures.ccApp, .exporting)
        let busy = try #require(StudioPresenter.screen(exporting, appearance: .system, context: Self.context).room?.export)
        #expect(busy.label == "Exporting…" && busy.isBusy && busy.line == nil)

        var failed = state
        failed.exportChanged(StudioFixtures.ccApp, .failed("pow/cc-app predates the export. Update it."))
        let failure = try #require(StudioPresenter.screen(failed, appearance: .system, context: Self.context).room?.export)
        #expect(failure.label == "Export" && failure.line == "The export failed: pow/cc-app predates the export. Update it." && failure.lineTone == .danger)

        var saved = state
        saved.exportChanged(StudioFixtures.ccApp, .saved("cc-app-board.md"))
        let done = try #require(StudioPresenter.screen(saved, appearance: .system, context: Self.context).room?.export)
        #expect(done.line == "Saved the export as cc-app-board.md." && done.lineTone == nil)
        // The panel closed without saving: nothing to say.
        saved.exportChanged(StudioFixtures.ccApp, nil)
        #expect(try #require(StudioPresenter.screen(saved, appearance: .system, context: Self.context).room?.export).line == nil)

        // Another board's export says nothing in this room.
        var elsewhere = state
        elsewhere.exportChanged(StudioFixtures.commitcycle, .exporting)
        #expect(try #require(StudioPresenter.screen(elsewhere, appearance: .system, context: Self.context).room?.export).isBusy == false)
    }

    @Test func aRoomWithNoKeyOrNoCoreHasNothingToExportAndNoGitHubRow() throws {
        var state = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: StudioFixtures.ccApp)
        state.coreChanged(.stopped)
        let stopped = try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).room)
        #expect(stopped.export?.isEnabled == false)
        var view = StudioFixtures.ccAppView()
        view.status = .notPaired
        var refused = StudioFixtures.read([StudioFixtures.commitcycleView(), view], showing: StudioFixtures.ccApp)
        refused.select(StudioFixtures.ccApp)
        let room = try #require(StudioPresenter.screen(refused, appearance: .system, context: Self.context).room)
        #expect(room.github == nil && room.export?.isEnabled == false)
    }

    @Test func theModelSaysHowAnExportGoesAndTheActionReachesTheApp() {
        final class Pressed: @unchecked Sendable { var boards: [BoardName] = [] }
        let pressed = Pressed()
        let model = StudioModel(
            links: PairingFixtures.console!, appearance: AppearanceStore(holding: .system),
            actions: StudioActions(open: { _ in }, readAgain: { _ in }, showPairing: {}, setAppearance: { _ in }, exportBoard: { pressed.boards.append($0) }))
        model.actions.perform(.exportBoard(StudioFixtures.ccApp))
        #expect(pressed.boards == [StudioFixtures.ccApp])
        model.exportChanged(StudioFixtures.ccApp, .exporting)
        #expect(model.state.exports[StudioFixtures.ccApp] == .exporting)
    }
}

/// What may open outside the app (CC-36): the console's three kinds, and a pull request or a
/// commit of the board's repository on github.com. Nothing else of GitHub, and no address
/// the board wrote is opened as it wrote it.
@Suite struct GitHubLinkTests {
    let board = StudioFixtures.ccApp

    @Test func theGitHubLinksAreExactlyPullRequestsAndCommits() {
        #expect(GitHubLink.Kind.allCases == [.pullRequest, .commit])
    }

    @Test func aLinkIsMadeFromItsCheckedPartsAlone() throws {
        let pr = try #require(GitHubLink(board: board, repository: "pow/cc-app", target: .pullRequest(52)))
        #expect(pr.url.absoluteString == "https://github.com/pow/cc-app/pull/52" && pr.label == "#52" && pr.kind == .pullRequest)
        let commit = try #require(GitHubLink(board: board, repository: "Pow-2/cc.app_x", target: .commit("ABCDEF0123456789")))
        #expect(commit.url.absoluteString == "https://github.com/Pow-2/cc.app_x/commit/abcdef0123456789")
        #expect(commit.label == "abcdef0" && commit.target == .commit("abcdef0123456789"))
        #expect(GitHubLink(board: board, repository: "pow/cc-app", target: .commit(String(repeating: "a", count: 40))) != nil)
        #expect(GitHubLink(board: board, repository: "pow/cc-app", target: .commit("abc1234")) != nil)
    }

    @Test func aRepositoryANumberOrAShaGitHubCouldNotHaveMakesNoLink() {
        for repository in [
            "", "pow", "pow/", "/cc-app", "pow/cc-app/x", "pow/..", "pow/.", "-pow/cc-app", "pow/cc app", "pöw/cc-app", "pow/cc-app?x=1",
            "pow/cc-app#x", String(repeating: "a", count: 40) + "/x", "pow/" + String(repeating: "a", count: 101), "pow_x/cc-app",
        ] {
            #expect(GitHubLink(board: board, repository: repository, target: .pullRequest(1)) == nil, "\(repository)")
        }
        #expect(GitHubLink(board: board, repository: "pow/cc-app", target: .pullRequest(0)) == nil)
        #expect(GitHubLink(board: board, repository: "pow/cc-app", target: .pullRequest(-3)) == nil)
        for sha in ["", "abc123", String(repeating: "a", count: 41), "g123456", "abcdef1/../x", "abcdef1 ", "ａbcdef1"] {
            #expect(GitHubLink(board: board, repository: "pow/cc-app", target: .commit(sha)) == nil, "\(sha)")
        }
    }

    @Test func anAddressIsALinkOnlyWhenItIsExactlyAPullRequestOrACommitOfTheRepository() throws {
        let accepted: [(String, GitHubLink.Target)] = [
            ("https://github.com/pow/cc-app/pull/52", .pullRequest(52)),
            ("https://github.com/POW/CC-App/pull/7", .pullRequest(7)),
            ("https://github.com/pow/cc-app/commit/0123abc", .commit("0123abc")),
        ]
        for (text, target) in accepted {
            let link = try #require(GitHubLink(URL(string: text)!, board: board, repository: "pow/cc-app"), "\(text)")
            #expect(link.target == target, "\(text)")
            // Opened, it is the address made from its parts, on the board's own spelling.
            #expect(link.url.path.hasPrefix("/pow/cc-app/"), "\(text)")
        }
        for text in [
            "http://github.com/pow/cc-app/pull/52", "https://github.com.evil.example/pow/cc-app/pull/52", "https://gist.github.com/pow/cc-app/pull/52",
            "https://github.com:443/pow/cc-app/pull/52", "https://me@github.com/pow/cc-app/pull/52", "https://github.com/pow/cc-app/pull/52?x=1",
            "https://github.com/pow/cc-app/pull/52#files", "https://github.com/pow/cc-app/pull/52/files", "https://github.com/pow/cc-app/pull/052",
            "https://github.com/pow/other/pull/52", "https://github.com/pow/cc-app/issues/52", "https://github.com/pow/cc-app/tree/main",
            "https://github.com/pow/cc-app/pull/52/", "https://github.com/pow/cc-app/commit/xyz1234", "https://dash.commitcycle.com/pow/cc-app/pull/52",
            "https://github.com/pow/cc-app/pull/%35%32", "https://github.com/pow/cc-app/pull/+52",
        ] {
            #expect(GitHubLink(URL(string: text)!, board: board, repository: "pow/cc-app") == nil, "\(text)")
        }
    }

    @Test func aGitHubLinkIsAPlaceOutsideTheAppAndTheGitHubPageOneInIt() throws {
        let link = try #require(GitHubLink(board: board, repository: "pow/cc-app", target: .pullRequest(1)))
        #expect(!Place.githubLink(link).isInApp && Place.githubLink(link).page == nil && Place.githubLink(link).board == board)
        #expect(Place.github(board).isInApp && Place.github(board).page == PageAddress(board: "pow/cc-app", place: .github))
        #expect(Place(PageAddress(board: "pow/cc-app", place: .github)) == .github(board))
    }
}
