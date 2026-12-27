import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// The zone map with what is live on each zone and who answers for it, the owners' page and
/// the board's settings (CC-34): what each says, in the console's order and words, what
/// VoiceOver reads of each row, and where each row leads.
@Suite @MainActor struct OwnersPagePresenterTests {
    static let context = StudioFixtures.model(StudioState()).context
    static let board = StudioFixtures.commitcycle

    func screen(_ kind: PageFixtures.Kind, _ name: String) throws -> PageScreen {
        try #require(StudioPresenter.screen(PageFixtures.state(kind, name), appearance: .system, context: Self.context).page)
    }

    func section(_ page: PageScreen, _ id: String) throws -> PageSection {
        try #require(page.sections.first { $0.id == id }, "no part \(id) in \(page.sections.map(\.id))")
    }

    func facts(_ section: PageSection) -> [String: PageFact] {
        var found: [String: PageFact] = [:]
        for case .facts(let facts) in section.blocks { for fact in facts { found[fact.label] = fact } }
        return found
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

    // MARK: - The zone map

    @Test func theZoneMapSaysWhatIsLiveOnEachZoneAndWhoAnswersForIt() throws {
        let page = try screen(.zones, "content")
        // The riskiest first, then by name, as the console's table sorts them.
        // CC-41: an owner signed in changes a zone of the board's copy, after the zones.
        #expect(page.sections.map(\.title) == [
            "Who answers", "Database schema", "Shared contracts", "Enforcement layers", "Brand and design system", "Changing a zone",
        ])
        #expect(page.sections.map(\.chip?.text) == [nil, "High risk", "High risk", "Medium risk", "Low risk", nil])
        #expect(try section(page, "who-answers").blocks == [
            .text(
                "1 zone routes approvals to somebody who cannot answer: Brand and design system. Nothing is blocked by it — the gate refuses and grants exactly as before — but a request filed against it waits on nobody. Add the address on the board's Members page, under its Settings here, or re-own the zone in .zones/zones.yml and run cycle sync. 1 zone still names cycle init's TODO@ placeholder as owner: Enforcement layers. A request filed against it is answered by an owner of this organization — the board takes the decision on it from nobody else. To send the next one to a person instead, name the owner in .zones/zones.yml and run cycle sync."
            )
        ])

        let schema = try section(page, "zone-schema")
        let told = facts(schema)
        #expect(told["Zone"]?.value == "schema")
        #expect(told["Policy"]?.value == "Deny — No writes without an approved request, even inside an active task.")
        #expect(told["Now"]?.value == "1 task has write access open · 1 waiting on owner")
        #expect(told["Owner"]?.value == "owner" && told["Owner"]?.place == .owners(Self.board))
        #expect(told["Owner"]?.voiceOver == "Owner: owner. Opens the owners")
        #expect(told["Address"]?.value == "owner@example.com")
        #expect(told["Answers for"]?.value == "2 zones · 1 request waiting across all of them")
        #expect(told["Membership"]?.value == "On the board · 3 seats in this organization")
        #expect(texts(schema) == ["Paths", "Tasks that declared it", "2 more tasks declared it"])
        let tasks = rows(schema).filter { $0.id != "paths" }
        #expect(tasks.map(\.eyebrow) == ["CC-1430", "CC-1431", "CC-1200"])
        #expect(tasks.map(\.chip?.text) == ["Access open", "Waiting", nil])
        #expect(tasks.map(\.place) == ["CC-1430", "CC-1431", "CC-1200"].map { .task(Self.board, $0) })
        #expect(tasks[0].lines == ["write · In Progress"])
        #expect(tasks[0].voiceOver == "CC-1430, Keep each zone's risk in its own column. Write, In Progress. Write access open.")
        let paths = try #require(rows(schema).first { $0.id == "paths" })
        #expect(paths.title == "2 paths" && paths.code == ["apps/api/migrations/**", "apps/api/src/db/schema/**"] && paths.place == nil)

        let brand = facts(try section(page, "zone-brand"))
        #expect(brand["Owner"]?.value == "design · not a member")
        #expect(brand["Membership"]?.value == "Not a member of this organization. A request filed against this zone routes to somebody who cannot answer it.")
        #expect(brand["Now"]?.value == "1 waiting on design")
        let enforcement = facts(try section(page, "zone-enforcement"))
        #expect(enforcement["Owner"]?.value == "TODO · no owner")
        #expect(enforcement["Membership"]?.value.hasPrefix("No owner yet: this address is cycle init's placeholder rather than a person") == true)
        let contracts = try section(page, "zone-contracts")
        #expect(facts(contracts)["Now"]?.value == "Closed — nothing has access right now")
        #expect(texts(contracts).last == "No task has declared this zone. Nothing on the board has asked to touch it. A zone with no declarations is not unused — it is a fence nobody has walked into.")
    }

    @Test func aBoardThatCouldNotSayWhoIsAMemberSaysWhyOnceAndTagsNoOwner() throws {
        let page = try screen(.zones, "long")
        let reason = "This board knows no members for this organization, so whether an owner is one of them cannot be established. An organization always has at least one member, so this is a board that cannot answer rather than an empty one."
        #expect(try section(page, "who-answers").blocks == [.text(reason)])
        let first = try #require(page.sections.dropFirst().first)
        #expect(facts(first)["Owner"]?.value == "an-owner-with-a-long-address")
        #expect(facts(first)["Membership"]?.value == reason)
        // CC-72: after the last zone's part, before an owner's change of a zone (CC-41), Next
        // to the zones on the next page: nothing says some are not listed.
        #expect(
            page.sections.last { $0.id != "change-a-zone" }?.blocks == [
                .listPager(
                    ListPager(
                        label: "1–60 of 65", voiceOver: "Zone map, zones 1 to 60 of 65", previous: nil, next: .list(.zones(Self.board), page: 1)))
            ])
        #expect(page.sections.last { $0.id != "change-a-zone" }?.title == "Zones on other pages")
        #expect(texts(first).contains("37 more tasks declared it"))
    }

    @Test func untilTheBoardsTasksAreReadNothingOnTheMapIsLive() throws {
        var state = PageFixtures.state(.zones, "content")
        let place = PageFixtures.place(.zones)
        var read = try #require(PageFixtures.read(place))
        read.tasksRead = false
        state.receive(read)
        let page = try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
        let schema = try section(page, "zone-schema")
        #expect(facts(schema)["Now"]?.value == "Not known yet: CC has not read the board's tasks.")
        #expect(facts(schema)["Answers for"]?.value == "2 zones")
        #expect(texts(schema).last == "Which tasks declared it shows once CC has read the board's tasks.")
        #expect(rows(schema).allSatisfy { $0.place == nil })
    }

    // MARK: - The owners

    @Test func theOwnersPageGroupsTheMapByWhoAnswersForItTheLongestQueueFirst() throws {
        let page = try screen(.owners, "content")
        #expect(page.eyebrow == Self.board.description && page.title == "Owners")
        #expect(page.sections.map(\.title) == ["Who answers", "owner", "design", "TODO", "Unassigned"])
        #expect(try section(page, "who-answers").blocks == [
            .text(
                "One of these people is not a member of this organization, so nothing routed to them can be answered: design@example.com. Add the address on the board's Members page, under its Settings here, or re-own those zones in .zones/zones.yml and run cycle sync. Nothing is blocked by it — the gate refuses and grants exactly as before."
            )
        ])
        #expect(page.sections.map(\.chip?.text) == [nil, nil, "Not a member", nil, nil])

        let owner = try section(page, "owner-owner@example.com")
        #expect(facts(owner).mapValues(\.value) == ["Address": "owner@example.com", "Zones": "2", "High risk": "2", "Waiting": "1"])
        #expect(texts(owner) == ["What owner owns", "Waiting on owner"])
        let zones = rows(owner).filter { $0.place == .zones(Self.board) }
        #expect(zones.map(\.title) == ["Shared contracts", "Database schema"])
        #expect(zones[1].lines == ["High risk · deny", "5 tasks declared it"] && zones[1].chip?.text == "1 waiting")
        #expect(zones[1].voiceOver == "Database schema, high risk, deny. 5 tasks declared it, 1 waiting. Opens the zone map")
        let waiting = rows(owner).filter { $0.place == .task(Self.board, "CC-1431") }
        #expect(waiting.map(\.title) == ["Show a zone's risk in the task drawer"])
        #expect(waiting.first?.lines == ["write on Database schema", "30\(StudioPresenter.noBreak)min ago"])

        let nobody = try section(page, "owner-none")
        #expect(facts(nobody)["Address"]?.value == "No owner declared for these zones")
        #expect(texts(nobody) == ["What nobody owns", "Waiting on Unassigned", "Nothing waiting. Every request against these zones has been decided."])
        #expect(texts(try section(page, "owner-TODO@example.com")).last == "Nothing waiting. Every request against TODO's zones has been decided.")

        let empty = try screen(.owners, "empty")
        #expect(empty.empty == PageEmpty(
            title: "Nobody owns anything here yet",
            text: "This board has no zone map, so there is nothing for an owner to answer for and no approval anyone can be waiting on."))
        #expect(try screen(.owners, "long").sections.first?.blocks.first == .text(
            "This board knows no members for this organization, so whether an owner is one of them cannot be established. An organization always has at least one member, so this is a board that cannot answer rather than an empty one."
        ))
    }

    // MARK: - The settings

    /// Signed out, it changes none of them (CC-41: AdminPresenterTests, signed in).
    @Test func theSettingsPageShowsWhatTheBoardHoldsInTheConsolesOrderAndChangesNone() throws {
        let page = try screen(.settings, "content")
        #expect(page.eyebrow == Self.board.description && page.title == "Settings")
        #expect(page.sections.map(\.title) == [
            "Changing these settings", "How this repository works", "When the hook cannot answer", "Agent pull requests", "Quality gates",
            "Proof and required checks", "Members and machines", "The organization's plan",
        ])

        let mode = try section(page, "mode")
        #expect(rows(mode).map(\.chip?.text) == [nil, "This board"])
        #expect(!texts(mode)[0].contains("Nobody has chosen"))
        #expect(rows(mode)[1].voiceOver.hasPrefix("Governance — zones with owners. This board's choice. Everything in memory"))
        let policy = try section(page, "failure-policy")
        #expect(rows(policy).map(\.id) == ["open", "closed", "reads", "journal"])
        #expect(rows(policy).map(\.chip?.text) == ["This board", nil, nil, nil])
        let pr = try section(page, "pr-policy")
        #expect(rows(pr).map(\.id) == ["off", "on", "never"])
        #expect(rows(pr)[0].chip?.text == "This board" && rows(pr)[1].chip == nil)
        #expect(rows(pr)[2].code == ["pr.merge", "pr.automerge", "trunk-push"])
        #expect(facts(pr).mapValues(\.value) == ["GitHub repository": "pow/commitcycle", "Credential": "CC_GITHUB_TOKEN"])

        // The five profiles, strongest last, whatever the board's tasks carry.
        let gates = try section(page, "gates")
        #expect(rows(gates).map(\.title) == ["none", "visual review", "API contract check", "regression suite", "QA sign-off"])
        #expect(rows(gates).map(\.chip?.text) == ["30 tasks", "9 tasks", "0 tasks", "3 tasks", "0 tasks"])
        #expect(rows(gates)[1].lines == ["Suggested by the design and frontend topics.", "21% of the board's tasks"])
        #expect(rows(gates)[2].lines.first == "Chosen by hand — no topic suggests it.")
        #expect(rows(gates)[0].lines.first == "No evidence at the close; the change manifest is the whole record.")

        let proof = try section(page, "proof")
        #expect(facts(proof).mapValues(\.value) == ["Where a verifier looks": "Preview, Staging", "Notes": "Open the preview of the branch, then the logs."])
        #expect(rows(proof).first?.code == ["build", "test"])
    }

    @Test func aSettingTheBoardRefusedSaysSoAndNoOptionIsMarkedAsItsAnswer() throws {
        let page = try screen(.settings, "long")
        let policy = try section(page, "failure-policy")
        #expect(rows(policy).allSatisfy { $0.chip == nil })
        #expect(texts(policy).last == "The failure policy this board holds could not be read, so it is unknown rather than open: pow/commitcycle refused the request (403): the failure policy is readable by the board's own members only.")
        #expect(texts(try section(page, "mode")).first?.hasSuffix("Nobody has chosen yet: this is the default for a repository with no zones.") == true)
        #expect(rows(try section(page, "pr-policy"))[1].chip?.text == "This board")

        // A board nobody configured: the board's defaults, and no tasks yet.
        let empty = try screen(.settings, "empty")
        #expect(empty.empty == nil)
        #expect(facts(try section(empty, "pr-policy"))["GitHub repository"]?.value == "Not set")
        let proof = try section(empty, "proof")
        #expect(facts(proof)["Where a verifier looks"]?.value == "Nowhere set")
        #expect(texts(proof).last == "None: a CI close requires no check by name.")
        #expect(rows(try section(empty, "gates")).map(\.chip?.text) == Array(repeating: "0 tasks", count: 5))
    }

    // MARK: - VoiceOver, places and the room

    /// Every row and fact of the three pages, in every state the catalog draws, has words for
    /// VoiceOver; a place is a page inside the app on the same board: a task, the zone map or
    /// the owners; and the settings lead only to the members and the machines (CC-41).
    @Test func everyRowIsReadByVoiceOverAndOpensAPageOfItsBoardInTheApp() throws {
        for kind in [PageFixtures.Kind.zones, .owners, .settings] {
            for name in PageFixtures.stateNames {
                let page = try screen(kind, name)
                for section in page.sections {
                    for row in rows(section) {
                        #expect(!row.voiceOver.isEmpty && row.voiceOver.contains(row.title), "\(kind) \(name): \(row.id)")
                        if let place = row.place {
                            #expect(place.isInApp && place.board == Self.board, "\(kind) \(name): \(place)")
                            switch place {
                            case .task, .zones, .members, .machines: break
                            default: Issue.record("\(kind) \(name): \(place)")
                            }
                        }
                        #expect(
                            kind != .settings || row.place == nil || [.members(Self.board), .machines(Self.board)].contains(row.place),
                            "\(name): \(row.id)")
                    }
                    for fact in facts(section).values {
                        #expect(!fact.voiceOver.isEmpty, "\(kind) \(name): \(fact.label)")
                        #expect(fact.place == nil || fact.place == .owners(Self.board), "\(kind) \(name): \(fact.label)")
                    }
                }
            }
        }
    }

    @Test func eachPageSaysWhatItReadsAndBackNamesIt() throws {
        let loading = try screen(.owners, "loading")
        #expect(loading.loading?.text == "Reading the owners from \(Self.board)…")
        #expect(try screen(.settings, "loading").loading?.text == "Reading the board's settings from \(Self.board)…")
        #expect(PagePresenter.back(to: .owners(Self.board)).voiceOver == "Back to Owners")
        #expect(PagePresenter.back(to: .settings(Self.board)).voiceOver == "Back to Settings")
    }

    @Test func theRoomOpensTheOwnersAndTheSettings() {
        let read = StudioFixtures.commitcycleView()
        #expect(StudioPresenter.owners(read, context: Self.context) == LinkRow(text: "1 owner · Owners", voiceOver: "1 owner. Owners", place: .owners(Self.board)))
        #expect(
            StudioPresenter.settings(read)
                == LinkRow(text: "Settings · Members · Machines", voiceOver: "Settings, members and machines", place: .settings(Self.board)))
        let empty = StudioFixtures.ccAppView()
        #expect(StudioPresenter.owners(empty, context: Self.context)?.text == "No owners yet")
        let unread = BoardView.Snapshot(board: Self.board.description, status: .unchecked)
        #expect(StudioPresenter.owners(unread, context: Self.context) == nil && StudioPresenter.settings(unread) == nil)
        // The room shows both, and a room whose key stopped working neither.
        let state = StudioFixtures.read([read, empty], showing: Self.board)
        let room = StudioPresenter.screen(state, appearance: .system, context: Self.context).room
        #expect(room?.owners?.place == .owners(Self.board) && room?.settings?.place == .settings(Self.board))
        var gone = read
        gone.status = .notPaired
        let rowless = StudioPresenter.screen(StudioFixtures.read([gone, empty], showing: Self.board), appearance: .system, context: Self.context).room
        #expect(rowless != nil && rowless?.owners == nil && rowless?.settings == nil)
    }
}
