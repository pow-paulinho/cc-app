import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// A task's mentions and the organization's plan (CC-42): the mentions waiting on a task, each
/// from which task, when, by whom and the board's words, opening the sending task's page; and
/// the plan on the Settings page, read with the person's session while someone is signed in,
/// and with no one, the way to sign in and no read at all. The app sends no mention, acknowledges
/// none and changes nothing of the plan.
@Suite @MainActor struct MentionsAndPlanTests {
    static let context = StudioFixtures.model(StudioState()).context
    let board = StudioFixtures.ccApp
    let nbsp = StudioPresenter.noBreak

    func screen(_ name: String) throws -> PageScreen {
        try #require(StudioPresenter.screen(PageFixtures.state(.task, name), appearance: .system, context: Self.context).page)
    }

    /// The page of a task the core read as given.
    func page(_ task: PageView.TaskPage) throws -> PageScreen {
        var state = PageFixtures.state(.task, "content")
        let address = try #require(PageFixtures.place(.task).page)
        var read = PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: StudioFixtures.iso(-9))
        read.task = task
        state.receive(read)
        return try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
    }

    func settings(_ state: StudioState) throws -> PageScreen {
        try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
    }

    func section(_ page: PageScreen, _ id: String) throws -> PageSection {
        try #require(page.sections.first { $0.id == id }, "no part \(id) in \(page.sections.map(\.id))")
    }

    func rows(_ section: PageSection) -> [PageRow] {
        section.blocks.flatMap { block -> [PageRow] in
            if case .rows(let rows) = block { return rows }
            return []
        }
    }

    func texts(_ section: PageSection) -> [String] {
        section.blocks.compactMap { block in
            switch block {
            case .text(let text), .empty(let text), .more(let text), .subheading(let text): text
            default: nil
            }
        }
    }

    func facts(_ section: PageSection) -> [PageFact] {
        section.blocks.flatMap { block -> [PageFact] in
            if case .facts(let facts) = block { return facts }
            return []
        }
    }

    // MARK: - A task's mentions

    @Test func eachMentionSaysFromWhichTaskWhenByWhomAndTheBoardsWordsAndOpensTheSendingTasksPage() throws {
        let mentions = try section(try screen("content"), "mentions")
        #expect(mentions.title == "Mentions" && mentions.count == "2")
        #expect(texts(mentions).first?.hasPrefix("What another task's agent told this one through pow/cc-app, not acknowledged yet.") == true)
        // A checkout is the sender's claim, as the board says it; CC acknowledges none.
        #expect(texts(mentions).first?.contains("claimed by its sender, not checked by the board") == true)
        #expect(texts(mentions).first?.contains("CC acknowledges none") == true)
        let shown = rows(mentions)
        #expect(shown.map(\.eyebrow) == ["From CC-13", "From CC-12"])
        #expect(shown.map(\.place) == [.task(board, "CC-13"), .task(board, "CC-12")])
        #expect(shown[0].title == "the board reader's view adds left_out_ids to every list; read them before you draw Show 30 more · zone app")
        #expect(shown[0].lines == ["35\(nbsp)min ago · Sent as machine:cycle on build-runner-2"])
        #expect(shown[1].lines == ["5\(nbsp)h ago · Sent as owner@example.com"])
        #expect(
            shown[1].voiceOver
                == "Mention from CC-12, 5\(nbsp)h ago, sent as owner@example.com: the menu's rows move to the reader; do not read them from the page. Opens CC-12")
        // Nothing on a mention writes: no decision, no button, no link out.
        #expect(shown.allSatisfy { $0.decisions.isEmpty && $0.links.isEmpty && $0.actions.isEmpty })
        #expect(mentions.blocks.allSatisfy { if case .writes = $0 { false } else if case .button = $0 { false } else { true } })
    }

    @Test func noneWaitingSaysSoAndMoreThanTheCoreHoldsSaysHowManyMore() throws {
        let empty = try section(try screen("empty"), "mentions")
        #expect(empty.count == "0" && texts(empty) == ["No mention waits on CC-14."] && rows(empty).isEmpty)
        let long = try section(try screen("long"), "mentions")
        #expect(rows(long).count == 10 && long.count == "13")
        #expect(texts(long).last == "3 more not listed here")
        #expect(rows(long).allSatisfy { $0.place == .task(board, $0.eyebrow?.replacingOccurrences(of: "From ", with: "") ?? "") })
    }

    @Test func beforeTheirReadAndWhenTheBoardRefusesItThePageSaysSoInTheirPlace() throws {
        #expect(texts(try section(try screen("spike"), "mentions")) == ["Reading the mentions of CC-14 from pow/cc-app…"])
        #expect(texts(try section(try screen("held"), "mentions")) == ["CC could not read the mentions: pow/cc-app has no mentions route to read."])
        // A core before CC-42 reads none: the page has no such part.
        var task = PageFixtures.task()
        task.mentions = nil
        #expect(try page(task).sections.contains { $0.id == "mentions" } == false)
    }

    @Test func aMentionWhoseSentenceNamesNoTaskIsShownWholeAndOpensNothing() throws {
        var task = PageFixtures.task()
        task.mentions = .read(.init(rows: [PageView.Mention(words: "a sentence in another shape")]))
        let row = try #require(rows(try section(try page(task), "mentions")).first)
        #expect(row.eyebrow == nil && row.place == nil && row.lines.isEmpty)
        #expect(row.voiceOver == "Mention: a sentence in another shape")
    }

    // MARK: - The organization's plan

    @Test func signedOutTheSettingsPageSaysHowToSignInAndNothingIsRead() throws {
        let state = AdminFixtures.settings(signedIn: false)
        #expect(state.adminShown == nil)
        let plan = try section(try settings(state), "organization-plan")
        #expect(plan.title == "The organization's plan")
        #expect(texts(plan) == [
            "The board shows the plan of pow to a person signed in to CC, never to this Mac's key. Choose Sign in… in CC's menu."
        ])
        #expect(rows(plan).isEmpty && facts(plan).isEmpty)
    }

    @Test func signedInItIsReadWithTheSessionAndShowsTheTeamPlanEachCapabilityOpen() throws {
        let reading = try section(try settings(AdminFixtures.settings(signedIn: true)), "organization-plan")
        #expect(texts(reading) == ["Reading the plan of pow from pow/commitcycle…"])
        let plan = try section(try settings(try #require(AdminFixtures.state(named: "settings-plan"))), "organization-plan")
        #expect(plan.chip?.text == "Team plan")
        #expect(facts(plan).map(\.value) == ["Team plan"])
        #expect(facts(plan).first?.voiceOver == "The plan of pow: Team plan")
        #expect(rows(plan).map(\.title) == [
            "Seats past the first", "Cross-person approvals", "The audit record across people", "The org-grade required check",
        ])
        #expect(rows(plan).map(\.chip?.text) == ["Open", "Open", "Open", "Open"])
        #expect(rows(plan).first?.voiceOver == "Seats past the first: open. Members beyond the first person of the organization.")
        #expect(texts(plan).contains("Free on every plan"))
        #expect(
            texts(plan).contains(
                "The board, cycle start, the grants the gate issues, the enforcement on each machine, the advisory check, an agent's approvals by a person and the audit record. No plan stands in front of these."
            ))
        #expect(texts(plan).last == "CC shows the plan and changes nothing of it.")
        // Nothing on the plan writes or opens anything.
        #expect(rows(plan).allSatisfy { $0.place == nil && $0.decisions.isEmpty })
    }

    @Test func aLapseClosesEachCapabilityAndShowsTheBoardsNoticeWordForWord() throws {
        let plan = try section(try settings(try #require(AdminFixtures.state(named: "settings-plan-lapsed"))), "organization-plan")
        #expect(plan.chip?.text == "Lapsed")
        #expect(facts(plan).map(\.value) == ["Team plan, lapsed"])
        #expect(rows(plan).map(\.chip?.text) == ["Closed", "Closed", "Closed", "Closed"])
        let notice = AdminFixtures.lapseNotice
        #expect(Array(texts(plan).prefix(4)) == [notice.headline, notice.changed, notice.unchanged, notice.action])
        // Solo mode says what it is, and that nothing of the Team plan is open.
        var state = AdminFixtures.settings(signedIn: true)
        state.receivedAdmin(
            AdminRead.Answer(board: AdminFixtures.board.description, list: .entitlement, status: .read, entitlement: AdminFixtures.entitlement(.solo)))
        let solo = try section(try settings(state), "organization-plan")
        #expect(facts(solo).map(\.value) == ["Solo mode"] && solo.chip?.text == "Solo mode")
        #expect(texts(solo).first == "pow is in Solo mode, the free tier: what the Team plan adds is closed, and what is free on every plan works.")
    }

    /// The board refuses the plan to a machine's key on purpose: should its refusal ever reach the
    /// page, it is shown in the board's words, and nothing of a plan is guessed.
    @Test func theBoardsRefusalToAMachineKeyIsShownInItsWordsAndNoPlanIsGuessed() throws {
        var state = AdminFixtures.settings(signedIn: true)
        state.receivedAdmin(
            AdminRead.Answer(board: AdminFixtures.board.description, list: .entitlement, status: .refused, http: 403, message: AdminFixtures.planRefusal))
        let plan = try section(try settings(state), "organization-plan")
        #expect(texts(plan) == [AdminFixtures.planRefusal])
        #expect(rows(plan).isEmpty && facts(plan).isEmpty && plan.chip == nil)
        let refused = try section(try settings(try #require(AdminFixtures.state(named: "settings-plan-refused"))), "organization-plan")
        #expect(texts(refused) == ["No such board."])
        // The core said to sign in, its session forgotten: the page says how.
        var ended = AdminFixtures.settings(signedIn: true)
        ended.receivedAdmin(
            AdminRead.Answer(
                board: AdminFixtures.board.description, list: .entitlement, status: .signedOut,
                message: "Sign in to see pow's plan: the board shows it to a person, never to this Mac's key."))
        #expect(texts(try section(try settings(ended), "organization-plan")) == [
            "Sign in to see pow's plan: the board shows it to a person, never to this Mac's key. Choose Sign in… in CC's menu."
        ])
        // A failure says so; with no core, nothing is read.
        var failed = AdminFixtures.settings(signedIn: true)
        failed.receivedAdmin(AdminRead.Answer(board: AdminFixtures.board.description, list: .entitlement, status: .failed, message: "No answer."))
        #expect(texts(try section(try settings(failed), "organization-plan")) == ["CC could not read the plan: No answer."])
        var stopped = AdminFixtures.settings(signedIn: true)
        stopped.coreChanged(.stopped)
        #expect(stopped.adminShown == nil)
    }

    @Test func whatWasReadWithOnePersonsSessionGoesWhenTheSignInChanges() throws {
        var state = try #require(AdminFixtures.state(named: "settings-plan"))
        #expect(state.admin[AdminFixtures.board]?.entitlement?.entitlement?.plan == .team)
        let before = state.adminShown?.generation
        state.signedIn = nil
        #expect(state.admin[AdminFixtures.board]?.entitlement == nil)
        #expect(state.adminShown == nil)
        // An answer that comes once nobody is signed in is not kept.
        state.receivedAdmin(AdminFixtures.planRead)
        #expect(state.admin[AdminFixtures.board]?.entitlement == nil)
        state.signedIn = AdminFixtures.signedIn
        #expect(state.adminShown?.lists == [.entitlement])
        #expect(state.adminShown?.generation != before)
    }
}
