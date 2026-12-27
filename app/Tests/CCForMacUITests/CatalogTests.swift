import CCFixtures
import CCForMacUI
import CCStudioModel
import CCTokens
import CoreGraphics
import Foundation
import Testing

/// The catalog RenderScreens draws, and the check it makes of every file it writes.
@Suite struct CatalogTests {
    @Test func theSpecimenAndTheCanaryComeFirst() {
        #expect(CCCatalog.entries.map(\.screen.id).prefix(2) == ["specimen", "canary"])
        #expect(CCSpecimen.entry.states.map(\.name) == ["colours", "type", "shapes", "icons"])
        #expect(CCCanary.entry.states.map(\.name) == ["default"])
    }

    @Test func eachKindOfPageIsDrawnInEveryStateAsTheStudiosWindowAfterTheStudio() throws {
        let ids = CCCatalog.entries.map(\.screen.id)
        let studio = try #require(ids.firstIndex(of: CCStudioPage.screen.id))
        let pages = PageFixtures.Kind.allCases.map { "studio-\($0.rawValue)" }
        #expect(Array(ids.dropFirst(studio + 1).prefix(pages.count)) == pages, "\(ids)")
        #expect(PageFixtures.stateNames == [
            "loading", "content", "long", "empty", "not-found", "unreachable", "refused", "not-paired",
        ])
        // CC-35: the task page's own states, after those every page has; and CC-40's review page,
        // with CC-51's what the board saw of a task whose pull requests are on main, of one the hook
        // never watched, and of a task closed.
        #expect(PageFixtures.taskStateNames == ["spike", "held", "failed-proofs", "triage", "review", "review-merged", "review-unwatched", "done"])
        for kind in PageFixtures.Kind.allCases {
            let entry = try #require(CCCatalog.entries.first { $0.screen.id == "studio-\(kind.rawValue)" })
            // A plan's page is drawn as a draft and closed besides (CC-30), a task's with its own (CC-35).
            #expect(entry.states.map(\.name) == PageFixtures.names(kind), "\(kind)")
            #expect(entry.screen.minimumSize == CCStudioPage.screen.minimumSize && entry.screen.isResizable, "\(kind)")
            #expect(entry.showsFocus, "\(kind)")
        }
    }

    @Test func theNotificationsWindowIsDrawnWithKindsOnKindsOffAndNotificationsDenied() throws {
        let entry = try #require(CCCatalog.entry(CCNotificationsPage.screen.id))
        #expect(
            entry.states.map(\.name) == ["kinds-on", "kinds-off", "permission-denied", "no-board-paired", "what-happened-off", "questions-off"])
        #expect(entry.states.map(\.name) == NotificationFixtures.all.map(\.name))
        #expect(entry.showsFocus && entry.screen.isResizable)
        #expect(entry.screen.title == "Notifications")
    }

    @Test func theFindPanelIsDrawnWithMatchesNoneAndABoardNotReadYet() throws {
        let entry = try #require(CCCatalog.entry(CCFindPage.screen.id))
        #expect(entry.states.map(\.name) == FindFixtures.all.map(\.name))
        #expect(["matches", "no-matches", "not-read-yet"].allSatisfy { entry.state(named: $0) != nil })
        #expect(entry.showsFocus && !entry.screen.isResizable)
        #expect(entry.screen.minimumSize == CCFindPage.size)
        #expect(entry.screen.title == "Find")
    }

    /// CC-55: the Office, as the Studio's window, in every state its task names, light and dark
    /// at the catalog's two sizes, as every state of the Studio is drawn.
    @Test func theOfficeIsDrawnWithOneBoardThreeBoardsAFailedReadNothingInProgressAndManyTasks() throws {
        let entry = try #require(CCCatalog.entry(CCStudioOffice.screen.id))
        #expect(entry.states.map(\.name) == OfficeFixtures.named.map { $0.name })
        #expect(
            ["one-board", "three-boards", "read-failed", "nothing-in-progress", "many-capped"].allSatisfy { entry.state(named: $0) != nil })
        #expect(entry.showsFocus && entry.screen.isResizable)
        #expect(entry.screen.minimumSize == CCStudioPage.screen.minimumSize)
        #expect(entry.screen.title == CCStudioPage.screen.title)
        // The floor the Office has at the window's two sizes, which the tests on Linux lay out.
        #expect(CCStudioOffice.floor(in: entry.screen.minimumSize) == OfficeLayout.Size(width: 174, height: 154))
        #expect(CCStudioOffice.floor(in: CCCatalog.wideSize) == OfficeLayout.Size(width: 294, height: 234))
    }

    @Test func theIslandIsDrawnCollapsedAndOpenedWithOneBoardThreeBoardsAndNothingWaiting() throws {
        let entry = try #require(CCCatalog.entry(CCIslandPage.screen.id))
        #expect(entry.states.map(\.name) == IslandFixtures.all.map(\.name))
        for size in ["one-board", "three-boards", "nothing-waiting", "with-questions"] {
            #expect(entry.state(named: "collapsed-\(size)") != nil, "\(size)")
            #expect(entry.state(named: "opened-\(size)") != nil, "\(size)")
        }
        // CC-78: closed with nothing waiting, closed with a count and open, without a notch.
        for name in ["no-notch-collapsed-nothing-waiting", "no-notch-collapsed-one-board", "no-notch-opened-one-board"] {
            #expect(entry.state(named: name) != nil, "\(name)")
        }
        #expect(!entry.showsFocus && !entry.screen.isResizable)
        #expect(entry.screen.title == "Island")
        // The page has room for the open Island with its most rows, from the screen's top, and
        // canvas round it.
        let opened = IslandState(isOpen: true, openedBy: .hover)
        let shapes = IslandFixtures.all.map { fixture in
            (fixture, IslandPlacement.geometry(of: IslandFixtures.screen(fixture), state: opened, on: fixture.display, metrics: CCIslandPage.metrics))
        }
        let tallest = shapes.map { fixture, shape in fixture.display.frame.maxY - shape.frame.minY }.max() ?? 0
        #expect(tallest < entry.screen.minimumSize.height)
        let widest = shapes.map { _, shape in shape.frame.width }.max() ?? 0
        #expect(widest < entry.screen.minimumSize.width)
    }

    @Test func theConfirmationSheetIsDrawnReadySendingAndRefused() throws {
        let entry = try #require(CCCatalog.entry(CCWriteSheetPage.screen.id))
        // CC-38's sheets follow CC-29's.
        #expect(entry.states.map(\.name) == (WriteFixtures.all + TaskFormFixtures.sheets).map(\.name))
        #expect(["ready", "sending", "refused", "task-new", "task-scope", "task-access"].allSatisfy { entry.state(named: $0) != nil })
        #expect(entry.showsFocus && !entry.screen.isResizable)
        #expect(entry.screen.minimumSize == CCWriteSheetPage.size)
        #expect(entry.screen.title == "Confirm a decision")
        // It fits under the Studio's title bar at the Studio's smallest.
        #expect(entry.screen.minimumSize.height < CCStudioPage.screen.minimumSize.height)
        #expect(entry.screen.minimumSize.width < CCStudioPage.screen.minimumSize.width)
    }

    @Test func theTaskFormsAreDrawnInEveryStateAndThePagesThatOpenThem() throws {
        let entry = try #require(CCCatalog.entry(CCTaskFormPage.screen.id))
        #expect(entry.states.map(\.name) == TaskFormFixtures.names)
        #expect(entry.showsFocus && !entry.screen.isResizable)
        #expect(entry.screen.minimumSize == CCWriteSheetPage.size)
        // It fits under the Studio's title bar at the Studio's smallest, as the confirmation sheet does.
        #expect(entry.screen.minimumSize.height < CCStudioPage.screen.minimumSize.height)
        let pages = try #require(CCCatalog.entry(CCTaskFormPage.pagesScreen.id))
        #expect(pages.states.map(\.name) == TaskFormFixtures.pageStates.map(\.name))
        #expect(pages.showsFocus && pages.screen.isResizable)
    }

    /// CC-40: each move's sheet, the decisions' sheet with the fields the move asks for, and a
    /// reviewer's as the person signed in, the closing gate's override among them. CC-83: the
    /// hand-in's as cycle in the task's worktree, and to the board with no worktree.
    @Test func eachMovesSheetIsDrawnReadyDoneRefusedAndWaitingForAPerson() throws {
        let entry = try #require(CCCatalog.entry(CCMoveSheetPage.screen.id))
        #expect(entry.states.map(\.name) == MoveFixtures.all.map(\.name))
        #expect(
            ["start", "start-done", "send-back-illegal", "check", "close", "check-signed-in", "close-override", "close-done"]
                .allSatisfy { entry.state(named: $0) != nil })
        #expect(
            ["hand-in-cycle", "hand-in-cycle-running", "hand-in-cycle-done", "hand-in-cycle-refused", "hand-in-board-no-worktree"]
                .allSatisfy { entry.state(named: $0) != nil })
        #expect(entry.showsFocus && !entry.screen.isResizable)
        #expect(entry.screen.minimumSize == CCWriteSheetPage.size)
        #expect(entry.screen.title == "Confirm a move")
    }

    /// A plan's forms and editor, and the confirmation of each of its writes (CC-39).
    @Test func aPlansFormsItsEditorAndEachOfItsWritesSheetsAreDrawn() throws {
        let forms = try #require(CCCatalog.entry(CCPlanSheetPage.screen.id))
        #expect(forms.states.map(\.name) == PlanWriteFixtures.forms.map(\.name) + PlanWriteFixtures.editors.map(\.name))
        #expect(forms.showsFocus && !forms.screen.isResizable)
        #expect(forms.screen.minimumSize.height < CCStudioPage.screen.minimumSize.height)
        #expect(forms.screen.minimumSize.width < CCStudioPage.screen.minimumSize.width)
        let writes = try #require(CCCatalog.entry(CCPlanSheetPage.writeScreen.id))
        #expect(writes.states.map(\.name) == PlanWriteFixtures.sheets.map(\.name))
        #expect(
            ["plan-activate-sign-in", "plan-activate-refused", "plan-activate-session-ended", "plan-change-person"].allSatisfy {
                writes.state(named: $0) != nil
            })
    }

    // MARK: Signing in (CC-37)

    @Test func theAccountWindowIsDrawnInEveryStateTheTaskNamesLastInTheCatalog() throws {
        let entry = try #require(CCCatalog.entry(CCAccountPage.screen.id))
        #expect(entry.states.map(\.name) == AccountFixtures.all.map(\.name))
        #expect(["email", "code-sent", "wrong-code", "expired-code", "signed-in", "revoking", "revoked"].allSatisfy { entry.state(named: $0) != nil })
        #expect(entry.showsFocus && entry.screen.isResizable)
        #expect(entry.screen.title == "Account")
        // CC-41's two, an owner's administration, follow it, CC-57's, this Mac's sessions,
        // CC-60's two, a session's start, CC-61's, a session's terminal, and CC-75's, the sheet
        // of a new project or repository.
        let after = [
            CCAdminPages.screen.id, CCAdminSheetPage.screen.id, CCSessionsPages.screen.id, CCSessionStartPages.sheetScreen.id,
            CCSessionStartPages.screen.id, CCSessionTerminalPages.screen.id, CCProjectSheetPage.screen.id,
        ]
        #expect(CCCatalog.entries.last { !after.contains($0.id) }?.id == CCAccountPage.screen.id)
        // The team board's decision is the sheet's, as the signed-in zone's owner.
        let sheet = try #require(CCCatalog.entry(CCWriteSheetPage.screen.id))
        #expect(["team-ready", "team-owner-check", "team-placeholder", "team-session-ended"].allSatisfy { sheet.state(named: $0) != nil })
    }

    // MARK: - CC-77

    /// Settings, each of its tabs: General with System chosen and with Dark and the Island off,
    /// Account signed out, and signed in with the person's projects (CC-75), Notifications on and
    /// off in System Settings, and Tools found, in no usual place and refused. It keeps one size,
    /// which holds the Account window's view and the Notifications window's under its row of
    /// tabs, and comes just before the Account window in the catalog.
    @Test func settingsIsDrawnTabByTabAtOneSizeThatHoldsEachWindowItHosts() throws {
        let entry = try #require(CCCatalog.entry(CCSettingsPage.screen.id))
        #expect(
            entry.states.map(\.name) == [
                "general", "general-dark-island-off", "account-signed-out", "account-signed-in", "notifications",
                "notifications-off-in-system-settings", "tools-found", "tools-not-found", "tools-refused",
            ])
        // Every tab is drawn, by the name its states start with.
        let drawn = Set(entry.states.map { String($0.name.prefix { $0 != "-" }) })
        #expect(drawn == Set(SettingsTab.allCases.map(\.rawValue)))
        #expect(entry.showsFocus && !entry.screen.isResizable)
        #expect(entry.screen.title == "Settings")
        // The Account and Notifications tabs are drawn from those windows' fixture states, by
        // name, and a name the fixtures lack would draw their first: each name is there.
        for name in ["email", "projects"] {
            #expect(AccountFixtures.state(named: name) != nil, "\(name)")
        }
        for name in ["kinds-on", "permission-denied"] {
            #expect(NotificationFixtures.state(named: name) != nil, "\(name)")
        }
        let size = entry.screen.minimumSize
        for hosted in [CCAccountPage.screen, CCNotificationsPage.screen] {
            #expect(size.width >= hosted.minimumSize.width, "\(hosted.id)")
            #expect(size.height >= hosted.minimumSize.height + CCSettingsPage.tabBar, "\(hosted.id)")
        }
        let ids = CCCatalog.entries.map(\.id)
        let index = try #require(ids.firstIndex(of: CCSettingsPage.screen.id))
        #expect(ids[index + 1] == CCAccountPage.screen.id)
    }

    @Test func theAccountWindowsProjectsAndTheSheetsOfANewProjectAndRepositoryAreDrawn() throws {
        // CC-75: the projects read, being read and failed, the forms, and each sheet, the offer to
        // pair among them; the sheet's entry right after the Account window's.
        let account = try #require(CCCatalog.entry(CCAccountPage.screen.id))
        #expect(
            ["projects", "reading-projects", "projects-failed", "new-project", "new-project-proposed", "new-repository", "new-repository-refused"]
                .allSatisfy { account.state(named: $0) != nil })
        let sheets = try #require(CCCatalog.entry(CCProjectSheetPage.screen.id))
        #expect(sheets.states.map(\.name) == ProjectFixtures.sheets.map(\.name))
        #expect(["project-create", "project-made", "project-repo", "project-repo-added"].allSatisfy { sheets.state(named: $0) != nil })
        #expect(sheets.showsFocus && !sheets.screen.isResizable && sheets.screen.minimumSize == CCWriteSheetPage.size)
        #expect(sheets.ground == .bgSolid)
        let ids = CCCatalog.entries.map(\.id)
        #expect(ids.firstIndex(of: CCAccountPage.screen.id).map { ids[$0 + 1] } == CCProjectSheetPage.screen.id)
    }

    @Test func anOwnersAdministrationIsDrawnPageByPageAndSheetBySheet() throws {
        // CC-41: the Settings page and the zone map signed in, Members and Machines in each
        // state, and the sheet of each change, a ticket made and a connector copied among them.
        let pages = try #require(CCCatalog.entry(CCAdminPages.screen.id))
        #expect(pages.states.map(\.name) == AdminFixtures.named.map(\.name))
        #expect(pages.showsFocus && pages.screen.isResizable)
        #expect(pages.screen.minimumSize == CCStudioPage.screen.minimumSize)
        let sheets = try #require(CCCatalog.entry(CCAdminSheetPage.screen.id))
        #expect(sheets.states.map(\.name) == AdminFixtures.sheets.map(\.name))
        #expect(["admin-mode", "admin-mode-refused", "admin-ticket-made", "admin-connector-copied"].allSatisfy { sheets.state(named: $0) != nil })
        // CC-82: the guided setup: the client choice, the wait, the prompt and what the setup
        // wrote; a connector's sheet before it is made, and once made, shown inside the command.
        #expect(
            ["machines-connect", "machines-waiting", "machines-wait-stopped", "machines-connected", "machines-setup-wrote", "machines-setup-not-found"]
                .allSatisfy { pages.state(named: $0) != nil })
        #expect(["admin-connector", "admin-connector-made"].allSatisfy { sheets.state(named: $0) != nil })
        #expect(sheets.showsFocus && !sheets.screen.isResizable && sheets.screen.minimumSize == CCWriteSheetPage.size)
    }

    // MARK: Orbit (CC-56)

    @Test func orbitIsDrawnForOneBoardThreeBoardsAFailedReadEmptyRingsAndCrowdedRings() throws {
        let entry = try #require(CCCatalog.entry(CCStudioOrbit.screen.id))
        #expect(entry.states.map(\.name) == OrbitFixtures.all.map(\.name))
        #expect(["one-board", "three-boards", "read-failed", "empty-rings", "crowded-rings"].allSatisfy { entry.state(named: $0) != nil })
        #expect(entry.showsFocus && entry.screen.isResizable)
        #expect(entry.screen.minimumSize == CCStudioPage.screen.minimumSize && entry.screen.title == CCStudioPage.screen.title)
        // The field Orbit has at the window's two sizes, and the sizes it is made of, which the
        // tests on Linux place it with.
        #expect(CCStudioOrbit.field(in: entry.screen.minimumSize) == OrbitSize(width: 698, height: 559))
        #expect(CCStudioOrbit.field(in: CCCatalog.wideSize) == OrbitSize(width: 1178, height: 879))
        #expect(
            CCStudioOrbit.metrics
                == OrbitLayout.Metrics(
                    margin: 16, gap: 8, bodyDisc: 40, bodyTag: OrbitSize(width: 128, height: 44), personDisc: 48,
                    personTag: OrbitSize(width: 48, height: 24), item: OrbitSize(width: 80, height: 24), labelHeight: 20, letter: 8,
                    labelInset: 8))
    }

    // MARK: A session's start (CC-60)

    @Test func aSessionsStartIsDrawnInEveryStateTheTaskNames() throws {
        // The sheet waiting, waiting for Touch ID, starting, started, refused by the gate in
        // cycle's words, refused before anything ran, its fetch failed, claude not run, no answer,
        // and Start again; a task's page offering a start, lacking what it needs and offering Start
        // again; and the session's place, each in light and dark.
        let sheets = try #require(CCCatalog.entry(CCSessionStartPages.sheetScreen.id))
        #expect(sheets.states.map(\.name) == SessionStartFixtures.sheets.map(\.name))
        #expect(
            ["session-start", "session-start-started", "session-start-refused-gate", "session-start-fetch-failed", "session-again"].allSatisfy {
                sheets.state(named: $0) != nil
            })
        #expect(sheets.showsFocus && !sheets.screen.isResizable && sheets.screen.minimumSize == CCWriteSheetPage.size)
        let pages = try #require(CCCatalog.entry(CCSessionStartPages.screen.id))
        #expect(pages.states.map(\.name) == SessionStartFixtures.named.map(\.name))
        #expect(["session-offer-start", "session-offer-needs", "session-place-started", "session-place-refused"].allSatisfy { pages.state(named: $0) != nil })
        #expect(pages.showsFocus && pages.screen.isResizable)
        #expect(pages.screen.minimumSize == CCStudioPage.screen.minimumSize && pages.screen.title == CCStudioPage.screen.title)
    }

    // MARK: A session's terminal (CC-61)

    @Test func aSessionsTerminalIsDrawnInEachOfItsWordsLastInTheCatalog() throws {
        // Opening, closing, detached, not listed, herdr-core not running, the terminal ended, the
        // core silent, not runnable and failed to start, each in light and dark, on its own
        // canvas: the slot lies below the fold of the session's place.
        let entry = try #require(CCCatalog.entry(CCSessionTerminalPages.screen.id))
        #expect(entry.states.map(\.name) == SessionTerminalFixtures.all.map(\.name))
        #expect(
            entry.states.map(\.name) == [
                "terminal-opening", "terminal-closing", "terminal-detached", "terminal-not-listed", "terminal-herdr-not-running",
                "terminal-ended", "terminal-core-silent", "terminal-not-runnable", "terminal-failed-to-start",
            ])
        #expect(entry.showsFocus && entry.screen.isResizable)
        #expect(entry.screen.minimumSize == CCStudioPage.screen.minimumSize && entry.screen.title == CCStudioPage.screen.title)
        #expect(CCCatalog.entries.last?.id == CCSessionTerminalPages.screen.id)
    }

    // MARK: The Terminal (CC-63)

    @Test @MainActor func theTerminalIsDrawnForOneBoardThreeBoardsAFailedReadNoSessionAndManySessions() throws {
        let entry = try #require(CCCatalog.entry(CCStudioTerminal.screen.id))
        #expect(entry.states.map(\.name) == TerminalFixtures.all.map(\.name))
        #expect(["one-board", "three-boards", "read-failed", "no-session", "many-sessions"].allSatisfy { entry.state(named: $0) != nil })
        #expect(entry.showsFocus && entry.screen.isResizable)
        #expect(entry.screen.minimumSize == CCStudioPage.screen.minimumSize && entry.screen.title == CCStudioPage.screen.title)
        // After Orbit's, the worlds in the switcher's order.
        let ids = CCCatalog.entries.map(\.screen.id)
        #expect(ids.firstIndex(of: CCStudioTerminal.screen.id) == ids.firstIndex(of: CCStudioOrbit.screen.id).map { $0 + 1 })
        // The characters a line holds across at the window's two sizes, in the world's monospaced
        // type: those the tests on Linux lay the Terminal out in.
        #expect(CCStudioTerminal.cells(in: entry.screen.minimumSize) == 83)
        #expect(CCStudioTerminal.cells(in: CCCatalog.wideSize) == 144)
    }

    // MARK: This Mac's sessions (CC-57)

    @Test func thisMacsSessionsAreDrawnInEveryStateTheTaskNames() throws {
        // The room's row and This Mac's line, no session, workers and Leads on two boards,
        // herdr-core stopped, the core reading and stopped, and the checkout checked, refused and
        // not chosen: each in light and dark, at the window's two sizes.
        let pages = try #require(CCCatalog.entry(CCSessionsPages.screen.id))
        #expect(pages.states.map(\.name) == SessionsFixtures.named.map(\.name))
        #expect(
            [
                "sessions-room", "sessions-none", "sessions-two-boards", "sessions-other-board", "sessions-herdr-stopped",
                "sessions-reading", "sessions-core-stopped", "sessions-checking", "sessions-refused-inside",
                "sessions-refused-other-board", "sessions-not-found",
            ].allSatisfy { pages.state(named: $0) != nil })
        #expect(pages.showsFocus && pages.screen.isResizable)
        #expect(pages.screen.minimumSize == CCStudioPage.screen.minimumSize)
    }

    // MARK: The sessions on SSH machines (CC-64)

    @Test func theSessionsOnSSHMachinesAreDrawnInEveryStateTheTaskNames() throws {
        // A host read, from each board's page; a host unreachable beside one read; two hosts
        // read; hosts refused and not read in each way, with a name refused in Machines; the core
        // reading them; and the core stopped: each in light and dark, at the window's two sizes.
        let pages = try #require(CCCatalog.entry(CCSessionsPages.screen.id))
        #expect(
            [
                "sessions-machine-read", "sessions-machine-other-board", "sessions-machine-unreachable", "sessions-machines-two",
                "sessions-machine-refused", "sessions-machine-not-read", "sessions-machine-reading", "sessions-machine-core-stopped",
            ].allSatisfy { pages.state(named: $0) != nil })
    }

    // MARK: Codex's sessions (CC-65)

    @Test func codexsSessionsAndTheEngineChoiceAreDrawn() throws {
        // The sheet with the choice of Claude Code or Codex, each chosen, and Start again with it;
        // a task's page offering either; a Codex session's place; and the sessions page with
        // Codex's rows: each in light and dark, with its focus walk.
        let sheets = try #require(CCCatalog.entry(CCSessionStartPages.sheetScreen.id))
        #expect(["session-start-engine", "session-start-codex", "session-again-engine"].allSatisfy { sheets.state(named: $0) != nil })
        let pages = try #require(CCCatalog.entry(CCSessionStartPages.screen.id))
        #expect(["session-offer-engines", "session-place-codex"].allSatisfy { pages.state(named: $0) != nil })
        let sessions = try #require(CCCatalog.entry(CCSessionsPages.screen.id))
        #expect(sessions.state(named: "sessions-codex") != nil)
        #expect(sheets.showsFocus && pages.showsFocus && sessions.showsFocus)
    }

    @Test func everyScreenAndStateHasANameOfItsOwnThatAFileCanTake() {
        let ids = CCCatalog.entries.map(\.screen.id)
        #expect(Set(ids).count == ids.count)
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        for entry in CCCatalog.entries {
            #expect(!entry.states.isEmpty, "\(entry.id) has no state")
            let names = entry.states.map(\.name)
            #expect(Set(names).count == names.count, "\(entry.id): \(names)")
            for name in [entry.screen.id] + names {
                #expect(!name.isEmpty && Set(name).isSubset(of: allowed), "\(name)")
            }
            #expect(!entry.screen.title.isEmpty)
            let minimum = entry.screen.minimumSize
            #expect(minimum.width > 0 && minimum.height > 0)
            #expect(minimum.width <= CCCatalog.wideSize.width && minimum.height <= CCCatalog.wideSize.height)
        }
    }

    @Test func everyStateIsDrawnInBothThemesAtBothSizes() {
        let pictures = CCCatalog.pictures
        // A window a person can resize is drawn at its minimum size and at 1440x960; the one
        // that keeps one size, the onboarding's, the find panel's, the Island's, the
        // confirmation sheet's, a task's form's, a plan's sheets' or Settings', at that size only.
        let resizable = CCCatalog.entries.filter(\.screen.isResizable).reduce(0) { $0 + $1.states.count }
        let fixed = CCCatalog.entries.filter { !$0.screen.isResizable }.reduce(0) { $0 + $1.states.count }
        #expect(
            CCCatalog.entries.filter { !$0.screen.isResizable }.map(\.id) == [
                "onboarding", "find", "island", "write-sheet", "task-form", "move-sheet",
                // CC-39.
                "plan-sheet", "plan-write-sheet",
                // CC-77: Settings, as a Mac app's Settings window, one size.
                "settings",
                // CC-75: a new project or repository, after the Account window.
                "project-sheet",
                // CC-41.
                "admin-sheet",
                // CC-60: a session's start.
                "session-start-sheet",
            ])
        #expect(pictures.count == resizable * 2 * 2 + fixed * 2)
        for entry in CCCatalog.entries {
            let sizes = CCCatalog.sizes(of: entry.screen).map(\.name)
            #expect(sizes == (entry.screen.isResizable ? ["minimum", "1440x960"] : ["minimum"]), "\(entry.id): \(sizes)")
        }
        #expect(Set(pictures.map(\.file)).count == pictures.count)
        let first = pictures.prefix(4).map(\.file)
        #expect(first == [
            "specimen-colours-light-minimum.png", "specimen-colours-light-1440x960.png",
            "specimen-colours-dark-minimum.png", "specimen-colours-dark-1440x960.png",
        ])
        let wide = pictures[1]
        #expect(wide.pixelWidth == 2880 && wide.pixelHeight == 1920)
    }
}

/// The check fails a file that is missing, one flat colour (within a few levels), of another
/// size or not sRGB, and passes one that shows something.
@Suite struct PictureCheckTests {
    let spec = CCPictureSpec(
        screen: "planted", state: "case", theme: .light, size: CCPictureSpec.minimum, points: CGSize(width: 8, height: 4))

    @Test func aMissingFileFails() throws {
        let folder = try temporaryFolder()
        #expect(CCPictureCheck.problem(with: spec, in: folder) == "planted-case-light-minimum.png: no file")
    }

    @Test func aFlatFileFailsAndOneThatShowsSomethingPasses() throws {
        let folder = try temporaryFolder()
        try CCPicture(image: try image(width: 16, height: 8, marked: false), points: spec.points)
            .write(to: folder.appendingPathComponent(spec.file))
        let flat = CCPictureCheck.problem(with: spec, in: folder)
        #expect(flat?.contains("one flat colour") == true, "\(flat ?? "no problem")")

        try CCPicture(image: try image(width: 16, height: 8, marked: true), points: spec.points)
            .write(to: folder.appendingPathComponent(spec.file))
        #expect(CCPictureCheck.problem(with: spec, in: folder) == nil)
    }

    @Test func aPictureALevelOrTwoOffOneColourIsFlatAndOneFourOffIsNot() throws {
        let folder = try temporaryFolder()
        // A live capture of a window that draws nothing: the canvas, and the few pixels of its
        // rounded corners a level or two off it.
        try CCPicture(image: try nearlyFlat(width: 16, height: 8, off: 6, levels: 2), points: spec.points)
            .write(to: folder.appendingPathComponent(spec.file))
        let flat = CCPictureCheck.problem(with: spec, in: folder)
        #expect(flat?.contains("one flat colour") == true, "\(flat ?? "no problem")")

        try CCPicture(image: try nearlyFlat(width: 16, height: 8, off: 1, levels: 4), points: spec.points)
            .write(to: folder.appendingPathComponent(spec.file))
        #expect(CCPictureCheck.problem(with: spec, in: folder) == nil)
    }

    @Test func aFileOfAnotherSizeFails() throws {
        let folder = try temporaryFolder()
        try CCPicture(image: try image(width: 8, height: 4, marked: true), points: spec.points)
            .write(to: folder.appendingPathComponent(spec.file))
        let problem = CCPictureCheck.problem(with: spec, in: folder)
        #expect(problem == "planted-case-light-minimum.png: 8x4 pixels, not 16x8")
    }

    @Test func aFileInAnotherColourSpaceFails() throws {
        let folder = try temporaryFolder()
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        try CCPicture(image: try image(width: 16, height: 8, marked: true, in: space), points: spec.points)
            .write(to: folder.appendingPathComponent(spec.file))
        #expect(CCPictureCheck.problem(with: spec, in: folder) == "planted-case-light-minimum.png: not sRGB")
    }

    @Test func aFileThatIsNoPNGFails() throws {
        let folder = try temporaryFolder()
        try Data("not a picture".utf8).write(to: folder.appendingPathComponent(spec.file))
        let problem = CCPictureCheck.problem(with: spec, in: folder)
        #expect(problem == "planted-case-light-minimum.png: not a PNG ImageIO can read")
    }

    /// An image of sRGB grey 128, its first `off` pixels `levels` redder, written byte by byte so
    /// that nothing rounds them.
    private func nearlyFlat(width: Int, height: Int, off: Int, levels: UInt8) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 128, count: width * height * 4)
        for pixel in 0..<width * height {
            bytes[pixel * 4 + 3] = UInt8.max
        }
        for pixel in 0..<off {
            bytes[pixel * 4] = 128 + levels
        }
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        return try #require(
            CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    /// An image of one grey, with one pixel of another when `marked`.
    private func image(width: Int, height: Int, marked: Bool, in space: CGColorSpace? = nil) throws -> CGImage {
        let space = try #require(space ?? CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if marked {
            context.setFillColor(CGColor(gray: 0.1, alpha: 1))
            context.fill(CGRect(x: 1, y: 1, width: 1, height: 1))
        }
        return try #require(context.makeImage())
    }
}
